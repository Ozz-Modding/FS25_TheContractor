-- 225: goodwill and loans (TheContractorGoodwill).
--   REQUEST  client to server: a farm asks to borrow a farmer's machine for
--            some days. The server checks it (requestBorrow) and answers the
--            asking connection alone with a RESULT.
--   RESULT   server to the asker: the problem, or none (agreed).
--   BALANCE  server to all: a farm's goodwill with a farmer.
--   LOAN     server to all: a loan, new or changed (what clients hold of it).
--   REMOVED  server to all: a loan's over.

TCGoodwillEvent = {}
local TCGoodwillEvent_mt = Class(TCGoodwillEvent, Event)

InitEventClass(TCGoodwillEvent, "TCGoodwillEvent")

TCGoodwillEvent.KIND = {
    REQUEST = 1,
    RESULT = 2,
    BALANCE = 3,
    LOAN = 4,
    REMOVED = 5,
}
local KIND = TCGoodwillEvent.KIND

function TCGoodwillEvent.emptyNew()
    return Event.new(TCGoodwillEvent_mt)
end

function TCGoodwillEvent.newRequest(farmId, farmerId, machineId, days)
    local self = TCGoodwillEvent.emptyNew()
    self.kind = KIND.REQUEST
    self.farmId, self.farmerId, self.machineId, self.days = farmId, farmerId, machineId, days
    return self
end

function TCGoodwillEvent.newResult(farmerId, machineId, problem)
    local self = TCGoodwillEvent.emptyNew()
    self.kind = KIND.RESULT
    self.farmerId, self.machineId, self.problem = farmerId, machineId, problem
    return self
end

function TCGoodwillEvent.newBalance(farmId, farmerId, balance)
    local self = TCGoodwillEvent.emptyNew()
    self.kind = KIND.BALANCE
    self.farmId, self.farmerId, self.balance = farmId, farmerId, balance
    return self
end

function TCGoodwillEvent.newLoan(loan)
    local self = TCGoodwillEvent.emptyNew()
    self.kind = KIND.LOAN
    self.loan = loan
    return self
end

function TCGoodwillEvent.newLoanRemoved(loanId)
    local self = TCGoodwillEvent.emptyNew()
    self.kind = KIND.REMOVED
    self.loanId = loanId
    return self
end

function TCGoodwillEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.kind)
    if self.kind == KIND.REQUEST then
        streamWriteInt32(streamId, self.farmId)
        streamWriteInt32(streamId, self.farmerId)
        streamWriteInt32(streamId, self.machineId)
        streamWriteInt32(streamId, self.days)
    elseif self.kind == KIND.RESULT then
        streamWriteInt32(streamId, self.farmerId)
        streamWriteInt32(streamId, self.machineId)
        streamWriteString(streamId, self.problem or "")
    elseif self.kind == KIND.BALANCE then
        streamWriteInt32(streamId, self.farmId)
        streamWriteInt32(streamId, self.farmerId)
        streamWriteInt32(streamId, self.balance)
    elseif self.kind == KIND.LOAN then
        TheContractorGoodwill.writeLoan(streamId, self.loan)
    else
        streamWriteInt32(streamId, self.loanId)
    end
end

function TCGoodwillEvent:readStream(streamId, connection)
    self.kind = streamReadUInt8(streamId)
    if self.kind == KIND.REQUEST then
        self.farmId = streamReadInt32(streamId)
        self.farmerId = streamReadInt32(streamId)
        self.machineId = streamReadInt32(streamId)
        self.days = streamReadInt32(streamId)
    elseif self.kind == KIND.RESULT then
        self.farmerId = streamReadInt32(streamId)
        self.machineId = streamReadInt32(streamId)
        local problem = streamReadString(streamId)
        self.problem = problem ~= "" and problem or nil
    elseif self.kind == KIND.BALANCE then
        self.farmId = streamReadInt32(streamId)
        self.farmerId = streamReadInt32(streamId)
        self.balance = streamReadInt32(streamId)
    elseif self.kind == KIND.LOAN then
        self.loan = TheContractorGoodwill.readLoan(streamId)
    else
        self.loanId = streamReadInt32(streamId)
    end
    self:run(connection)
end

function TCGoodwillEvent:run(connection)
    local goodwill = g_currentMission.TheContractor.Goodwill
    if goodwill == nil then
        return
    end
    if self.kind == KIND.REQUEST then
        if not g_currentMission:getIsServer() then
            return
        end
        local problem = goodwill:requestBorrow(self.farmId, self.farmerId, self.machineId, self.days)
        connection:sendEvent(TCGoodwillEvent.newResult(self.farmerId, self.machineId, problem))
    elseif self.kind == KIND.RESULT then
        if connection:getIsServer() then
            goodwill:onBorrowResult(self.farmerId, self.machineId, self.problem)
        end
    elseif connection:getIsServer() then
        if self.kind == KIND.BALANCE then
            goodwill:applyBalance(self.farmId, self.farmerId, self.balance)
        elseif self.kind == KIND.LOAN then
            goodwill:applyLoan(self.loan)
        else
            goodwill:applyLoanRemoved(self.loanId)
        end
    end
end
