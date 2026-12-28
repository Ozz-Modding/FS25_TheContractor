-- 265, 266: the game for the recalculated fields' tests: the real scan,
-- subsystem and event, vanilla's Field and its manager cut down to what's
-- used, and made-up ground. Returns { setup, rect }.

local OWNED, BARE, FARMERS, LET = 1, 2, 3, 4
local FARM = 1

local function rect(x1, z1, x2, z2)
    return function(x, z)
        return x > x1 and x < x2 and z > z1 and z < z2
    end
end

-- The game: farmlands 1 to 4 in a row, 100 m square, 1, 3 and 4 with a field
-- drawn 10 m in from the edges.
local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end

    world.nodes, world.nextNode = {}, 1
    createTransformGroup = function()
        world.nextNode = world.nextNode + 1
        world.nodes[world.nextNode] = { 0, 0, 0 }
        return world.nextNode
    end
    getRootNode = function() return 1 end
    link = function() end
    delete = function(node) world.nodes[node] = nil end
    setWorldTranslation = function(node, x, y, z) world.nodes[node] = { x, y, z } end
    getWorldTranslation = function(node) return unpack(world.nodes[node]) end
    getTerrainHeightAtWorldPos = function() return 0 end
    local function addNode(x, z)
        local node = createTransformGroup()
        setWorldTranslation(node, x, 0, z)
        return node
    end
    -- The middle of the corners: enough for a square.
    MathUtil = {
        getPolygonLabel = function(nodes)
            local x, z = 0, 0
            for _, node in ipairs(nodes) do
                x, z = x + world.nodes[node][1], z + world.nodes[node][3]
            end
            return x / #nodes, z / #nodes
        end,
        getYRotationFromDirection = function(dx, dz) return math.atan2(dx, dz) end,
    }
    FSDensityMapUtil = { convertToDensityMapAngle = function(angle) return angle end }
    DensityMapPolygon = { new = function()
        return { points = {}, addPolygonPoint = function(self, x, z) table.insert(self.points, { x, z }) end }
    end }

    Field = {}
    Field.__index = Field
    function Field.new()
        return setmetatable({ polygonPoints = {}, areaHa = 1, posX = 0, posZ = 0, isMissionAllowed = true }, Field)
    end
    function Field:getId() return self.farmland ~= nil and self.farmland.id or nil end
    function Field:getName() return self.farmland:getName() end
    function Field:getFarmland() return self.farmland end
    function Field:getOwner() return g_farmlandManager:getFarmlandOwner(self.farmland.id) end
    function Field:delete() world.fieldsDeleted = (world.fieldsDeleted or 0) + 1 end
    function Field:setFarmland(farmland) self.farmland = farmland end
    function Field:getAreaHa() return self.areaHa end
    function Field:getPolygonPoints() return self.polygonPoints end
    function Field:getDensityMapPolygon() return self.densityMapPolygon end

    -- The map's labels, there now.
    world.labels = {}
    FarmlandHotspot = {}
    FarmlandHotspot.__index = FarmlandHotspot
    function FarmlandHotspot.new() return setmetatable({}, FarmlandHotspot) end
    function FarmlandHotspot:setFarmland(farmland) self.farmland, self.name = farmland, farmland:getName() end
    function FarmlandHotspot:setWorldPosition(x, z) self.x, self.z = x, z end
    function FarmlandHotspot:updateColors() end
    function FarmlandHotspot:setOwnerFarmId(farmId)
        self.farmId = farmId
        self:updateColors()
    end
    function FarmlandHotspot:delete() self.isDeleted = true end
    g_currentMission.addMapHotspot = function(_, hotspot) table.insert(world.labels, hotspot) end
    g_currentMission.removeMapHotspot = function(_, hotspot) table.removeElement(world.labels, hotspot) end
    FieldManager = { loadFromXMLFile = function() world.fieldsRead = #g_fieldManager.fields end }
    g_fieldManager = setmetatable({ fields = {}, farmlandIdFieldMapping = {}, updateTasks = {},
        pendingFieldUpdatesMapping = {} }, { __index = FieldManager })
    function FieldManager:addField(field) table.insert(self.fields, field) end
    function FieldManager:getFields() return self.fields end
    function FieldManager:getFieldById(id) return self.farmlandIdFieldMapping[id] end

    world.owners = { [OWNED] = FARM, [BARE] = FARM }
    world.farmlands = {}
    g_farmlandManager = {
        getFarmlandById = function(_, id) return world.farmlands[id] end,
        getFarmlandOwner = function(_, id) return world.owners[id] or 0 end,
        getFarmlandIdAtWorldPosition = function(_, x) return math.floor(x / 100) + 1 end,
    }
    for id = 1, 4 do
        local left = (id - 1) * 100
        local farmland = { id = id, getId = function() return id end, getName = function() return tostring(id) end }
        farmland.getBoundingBox = function() return left, 0, left + 100, 100 end
        farmland.setField = function(self, field) self.field = field end
        world.farmlands[id] = farmland
        if id ~= BARE then
            local field = Field.new()
            field.polygonPoints = { addNode(left + 10, 10), addNode(left + 90, 10), addNode(left + 90, 90),
                addNode(left + 10, 90) }
            field.densityMapPolygon = { isMaps = true }
            field.areaHa, field.posX, field.posZ = 0.64, left + 50, 50
            field.nameIndicator = addNode(left + 80, 50)
            field:setFarmland(farmland)
            farmland.field = field
            g_fieldManager:addField(field)
            g_fieldManager.farmlandIdFieldMapping[id] = field
        end
    end

    -- The ground: farmlandId -> isField(x from the farmland's left, z).
    world.ground = { [OWNED] = rect(10, 10, 90, 90), [LET] = rect(10, 10, 90, 90) }
    bit32 = { band = function(a) return a end, rshift = function(a) return a end }
    FieldDensityMap = { GROUND_TYPE = 1 }
    getDensityAtWorldPos = function(_, x, _, z)
        local isField = world.ground[math.floor(x / 100) + 1]
        return isField ~= nil and isField(x % 100, z) and 1 or 0
    end
    g_currentMission.fieldGroundSystem = { getDensityMapData = function() return 1, 0, 4 end,
        getGroundAngleMaxValue = function() return 7 end }

    world:load("src/util/TCFieldScan.lua")
    FieldGroundType, FieldSprayType = FieldGroundType or {}, FieldSprayType or {}
    world:load("src/util/TCFieldPreparation.lua")
    world:load("src/util/TCAuctionCrowd.lua")
    world:load("src/business/Fields.lua")
    world:load("src/events/TCRecalculateFieldsEvent.lua")
    world.statesRead = {}
    TCPrecisionFarming = { updateFieldState = function(field) table.insert(world.statesRead, field) end }
    world.maskRefreshes = 0
    TCJobFieldMask = { refresh = function() world.maskRefreshes = world.maskRefreshes + 1 end }

    world.protected = {}
    local tc = g_currentMission.TheContractor
    tc.Jobs = { isFieldProtected = function(_, id) return world.protected[id] == true end }
    tc.LandLettings = { getLetting = function(_, id) return id == LET and { farmId = FARM } or nil end }
    tc.Fields = TheContractorFields.new()
    world.fields = tc.Fields

    world.sent, world.answers = {}, {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.sent, event) end }
    world.connection = { sendEvent = function(_, event) table.insert(world.answers, event.answer) end }
    world.player = { farmId = FARM }
    world.mayManage = true
    g_currentMission.getPlayerByConnection = function() return world.player end
    g_currentMission.getHasPlayerPermission = function() return world.mayManage end

    -- A player's request, and every frame until it's answered.
    function world:recalculate(farmlandId)
        TCRecalculateFieldsEvent.newRequest(farmlandId):run(self.connection)
        self.fields:update()
        return self.answers[#self.answers]
    end
    return world
end

return { setup = setup, rect = rect }
