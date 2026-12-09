-- A ball at the show's ball-throwing stall (205): a small dynamic body the
-- player picks up and throws with vanilla's hands (HandToolHands: hold the
-- throw action to charge it, let go to throw). Our own model
-- (i3d/showThrowBall.i3d, genShowPropsI3d.py): a soft ball, little bounce,
-- so one that drops into a bucket stays there. Not vanilla's DogBall, so
-- no farm dog fetches it.
--
-- A PhysicsObject (as 075's debris is a MountableObject): the server spawns
-- it on the stall's table (spawn) and registers it, so every client gets it
-- and vanilla's hands sync the pick-up and the throw. Never saved (not in
-- the ItemSystem): a go running at a save is refunded at load
-- (TheContractorShowThrow). Only the player on the go can pick it up, and
-- only before it's thrown (getCanBePickedUp asks the stall, on every
-- machine). The server reads where it is and whether it's been thrown
-- (vanilla's thrownFromPosition) each frame: TheContractorShowThrow.

TCShowBall = {}
local TCShowBall_mt = Class(TCShowBall, PhysicsObject)
InitObjectClass(TCShowBall, "TCShowBall")

TCShowBall.FILENAME = "i3d/showThrowBall.i3d"

-- How many frames after it's spawned the server keeps waking its body (it
-- starts asleep until the engine's made it, as 075's debris does).
TCShowBall.SETTLE_FRAMES = 30

function TCShowBall.new(isServer, isClient, customMt)
    local self = PhysicsObject.new(isServer, isClient, customMt or TCShowBall_mt)
    self.forcedClipDistance = 80
    self.sharedLoadRequestId = nil
    return self
end

function TCShowBall:load(x, y, z)
    local filename = Utils.getFilename(TCShowBall.FILENAME, TheContractor.dir)
    local root, sharedLoadRequestId = g_i3DManager:loadSharedI3DFile(filename, false, false)
    if root == nil or root == 0 then
        TCLog.warning("TheContractor: could not load the show's ball '%s'", filename)
        return false
    end
    self.sharedLoadRequestId = sharedLoadRequestId
    local node = getChildAt(root, 0)
    link(getRootNode(), node)
    delete(root)
    if x ~= nil then
        setTranslation(node, x, y, z)
    end
    self:setNodeId(node)
    if self.isServer then
        self.settleFramesLeft = TCShowBall.SETTLE_FRAMES
    end
    return true
end

function TCShowBall:delete()
    if self.sharedLoadRequestId ~= nil then
        g_i3DManager:releaseSharedI3DFile(self.sharedLoadRequestId)
        self.sharedLoadRequestId = nil
    end
    TCShowBall:superClass().delete(self)
end

function TCShowBall:register(alreadySent)
    TCShowBall:superClass().register(self, alreadySent)
    if self.settleFramesLeft ~= nil then
        self:raiseActive()
    end
end

-- The server wakes it whenever it's asleep for its first SETTLE_FRAMES, so
-- it drops onto the table (a wake-up before the engine's made the body is
-- lost, so it can't stop at the first frame that looks awake).
function TCShowBall:update(dt)
    if self.isServer and self.settleFramesLeft ~= nil and not self.isDeleted then
        if getIsSleeping(self.nodeId) then
            self:wakeUp()
        end
        self.settleFramesLeft = self.settleFramesLeft - 1
        if self.settleFramesLeft > 0 then
            self:raiseActive()
        else
            self.settleFramesLeft = nil
        end
    end
    TCShowBall:superClass().update(self, dt)
end

-- Server: a ball at (x, y, z), networked.
function TCShowBall.spawn(x, y, z)
    local ball = TCShowBall.new(true, g_client ~= nil)
    if not ball:load(x, y, z) then
        ball:delete()
        return nil
    end
    ball:register()
    return ball
end

function TCShowBall:readStream(streamId, connection)
    if self.nodeId == 0 then
        self:load()
    end
    TCShowBall:superClass().readStream(self, streamId, connection)
end

function TCShowBall:writeStream(streamId, connection)
    TCShowBall:superClass().writeStream(self, streamId, connection)
end

-- Vanilla's hands (HandToolHands:getCanPickUpNode): only the player on the
-- go, before it's thrown.
function TCShowBall:getCanBePickedUp(player)
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    local stall = tc ~= nil and tc.ShowThrow or nil
    return stall ~= nil and stall:canPickUp(self, player)
end
