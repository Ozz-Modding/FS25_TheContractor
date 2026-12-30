-- TCBaleLoaderCargo: a bale trailer's bales go with it when it's taken out
-- of physics, moved and put back (parking, any teleport).
--
-- Nodes are { x, parent }, along one axis. BaleLoader and the bale's mounting
-- are cut down from vanilla's, with what loses the bales kept: out of physics
-- it leaves them at the root, back in it takes their offset as it finds it.

local function getX(node)
    return node.x + (node.parent ~= nil and getX(node.parent) or 0)
end

local function newBale(world, node, offset)
    local bale = { nodeId = { x = offset, parent = node }, inPhysics = true, needsSaving = false, mounted = "kinematic" }
    function bale:unlink()
        self.nodeId.x, self.nodeId.parent = getX(self.nodeId), nil
        self.mountObject, self.mounted, self.inPhysics = nil, nil, true
    end
    function bale:mount(object, target, x)
        assertEquals(self.mountObject, nil, "vanilla only leaves physics for a bale that isn't mounted")
        self.nodeId.x, self.nodeId.parent = x, target
        self.mountObject, self.mounted, self.inPhysics = object, "default", false
    end
    function bale:unmount() self:unlink() end
    function bale:addToPhysics() self.inPhysics = true end
    function bale:removeFromPhysics() self.inPhysics = false end
    function bale:setNeedsSaving(needsSaving) self.needsSaving = needsSaving end
    world.bales[#world.bales + 1] = bale
    return #world.bales
end

local function setup()
    local world = stubs.install()
    world.bales = {}
    NetworkUtil.getObject = function(id) return world.bales[id] end
    localToLocal = function(node, target) return getX(node) - getX(target), 0, 0 end
    localRotationToLocal = function() return 0, 0, 0 end

    local function forEachBale(vehicle, func)
        local spec = vehicle.spec_baleLoader
        for _, place in pairs(spec.balePlaces) do
            for _, id in pairs(place.bales or {}) do func(world.bales[id], place.node) end
        end
        for _, id in ipairs(spec.startBalePlace.bales) do func(world.bales[id], spec.startBalePlace.node) end
    end
    BaleLoader = {
        removeFromPhysics = function(vehicle, superFunc)
            if not superFunc(vehicle) then return false end
            forEachBale(vehicle, function(bale)
                if bale.mounted ~= nil then
                    bale:unlink()
                    bale.needsSaving = true
                end
                bale:removeFromPhysics()
            end)
            return true
        end,
        addToPhysics = function(vehicle, superFunc)
            if not superFunc(vehicle) then return false end
            forEachBale(vehicle, function(bale, node)
                assertEquals(bale.mounted, nil, "let go before vanilla takes it")
                bale.nodeId.x, bale.nodeId.parent = localToLocal(bale.nodeId, node), node
                bale.mountObject, bale.mounted, bale.inPhysics, bale.needsSaving = vehicle, "kinematic", true, false
            end)
            return true
        end,
        onDelete = function() end,
    }
    world:load("src/util/TCBaleLoaderCargo.lua")

    local root = { x = 100 }
    local vehicle = { root = root, inPhysics = true }
    local place, start = { x = 1, parent = root }, { x = 3, parent = root }
    vehicle.spec_baleLoader = {
        balePlaces = { { node = place, bales = { newBale(world, place, 0.5) } }, { node = { x = 2, parent = root } } },
        startBalePlace = { node = start, bales = { newBale(world, start, 0.25) } },
    }
    for _, bale in ipairs(world.bales) do bale.mountObject = vehicle end
    function vehicle:remove()
        return BaleLoader.removeFromPhysics(self, function(v) v.inPhysics = false return true end)
    end
    function vehicle:add()
        return BaleLoader.addToPhysics(self, function(v)
            if v.inPhysics then return false end
            v.inPhysics = true
            return true
        end)
    end
    return world, vehicle
end

local function assertOnTrailer(world, vehicle)
    assertNear(getX(world.bales[1].nodeId), vehicle.root.x + 1.5, 0.001, "bale on its place")
    assertNear(getX(world.bales[2].nodeId), vehicle.root.x + 3.25, 0.001, "bale on the start place")
end

test("bales go with a trailer that's moved", function()
    local world, vehicle = setup()
    assertTrue(vehicle:remove())
    vehicle.root.x = 900
    assertTrue(vehicle:add())

    assertOnTrailer(world, vehicle)
    for _, bale in ipairs(world.bales) do
        assertEquals(bale.mounted, "kinematic", "mounted as vanilla has it")
        assertEquals(bale.inPhysics, true)
    end
end)

test("out of physics they're on the trailer, and saved only with it", function()
    local world, vehicle = setup()
    vehicle:remove()
    vehicle.root.x = 500

    assertOnTrailer(world, vehicle)
    for _, bale in ipairs(world.bales) do
        assertEquals(bale.mountObject, vehicle)
        assertEquals(bale.inPhysics, false)
        assertEquals(bale.needsSaving, false)
    end
end)

test("hidden, moved and taken out again before it's revealed, as parking does", function()
    local world, vehicle = setup()
    vehicle:remove()
    vehicle:remove()
    vehicle.root.x = 700
    vehicle:remove()
    vehicle:add()
    assertOnTrailer(world, vehicle)
end)

test("a bale deleted meanwhile is left out", function()
    local world, vehicle = setup()
    vehicle:remove()
    world.bales[1].isDeleted = true
    world.bales[1].unmount = function() error("deleted") end
    world.bales[1] = nil
    vehicle.spec_baleLoader.balePlaces[1].bales = {}
    vehicle.root.x = 300
    vehicle:add()
    assertNear(getX(world.bales[2].nodeId), 303.25, 0.001)
end)

test("a trailer deleted while out of physics leaves its bales in the world", function()
    local world, vehicle = setup()
    vehicle:remove()
    BaleLoader.onDelete(vehicle)
    for _, bale in ipairs(world.bales) do
        assertEquals(bale.nodeId.parent, nil)
        assertEquals(bale.inPhysics, true)
        assertEquals(bale.needsSaving, true)
    end
end)
