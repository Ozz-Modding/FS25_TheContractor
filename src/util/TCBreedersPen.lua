-- The breeders at the show (173, 188): the pure half, every machine.
-- TheContractorBreedersPen (src/business/BreedersPen.lua) has the
-- breeders, puts their trailers out, stocks them and sells from them on
-- the server; TCBreedersPenWorld talks to the player at their pens.
--
--   188, 193: the breeders (planBreeders): farmers who bring their stock to
--     the show, each in their own pen (TCShowScene's), up to MAX_BREEDERS,
--     as many as the showground holds. The map's farmers first; past them,
--     visiting breeders from out of the area (as 191's visiting ploughmen: a
--     name of their own, farmerId 0, a figure's look, nobody's person). 193: every class a breeder shows in
--     is contested (the user's call: one breeder alone won it all):
--     - The groups shown (TCShowClasses' groups: cattle, sheep, pigs, ...
--       never chickens, water buffalo or goats) are drawn by GROUP_WEIGHTS
--       (cattle most, then sheep, then pigs and horses alike: the user's
--       call), each with two breeders at least, as many groups as the pens
--       and the ring's slots take (a group's classes and its champion each
--       a slot; past what's left, fewer of its classes).
--     - Pens past two a group go to the groups shown, by the same weights,
--       MAX_PER_GROUP a group at most.
--     - A breeder brings one breed (the user's call), both sexes of it,
--       the breeders of a group on different breeds while the map has them.
--     - Their stock: STOCK's count for the group (premium only, the user's
--       call), spread over its classes their breed shows in, each animal in
--       its band's prime; their pen sized for it (TCShowScene.
--       getBreederPenSize). They enter ENTRIES_PER_CLASS of their animals in
--       each class they have stock for, and a class with fewer than two
--       breeders' entries has none (trimToContested).
--   199: past the competitors, exhibitors: breeders who come to sell and
--     be seen, not to show (exhibitOnly, no entries; the user's call:
--     plenty of breeders' pens make the day). They take the pens the
--     competitors leave, any group a breeder can bring (shown in the ring
--     or not) by GROUP_WEIGHTS, MAX_PER_GROUP a group counting its
--     competitors, their stock spread over their breed's classes as a
--     competitor's is.
--   Selling with RealisticLivestock only (its RealisticLivestockAPI, through
--     TCRealisticLivestock.getAPI): a base-game animal of a subtype is like
--     any other, so there'd be nothing to sell. Without it the breeders
--     still come, their animals looks only.
--   RL's stock: each breeder's in a livestock trailer of theirs behind
--     their pen, made by RL at its "premium" quality (QUALITY) at the
--     planned subtype and age. One that comes out sick is drawn again, up
--     to TRIES times.
--   The trailers belong to a spare farm id (pickFarmId: the highest with no
--     farm, 8 then 7 ...), because RL's API only stocks a trailer a real
--     farm id owns. No spare id, nothing to sell at that show: the
--     breeders bring their animals as they do without RL.
--   The price: RL's own value for the animal (what it pays a seller) times
--     MARKUP, which stays above 1, or buying here and selling straight back
--     would make money. RL's value is a game price: never scaled.
--   Delivery: into one of the buyer's livestock trailers at the show (in
--     the trailer lines, or within REACH of the breeder's pen), free; or straight
--     to one of their husbandries with room, for DELIVERY_FEE (a haulier's
--     local run at a real UK rate, through Settings:scaleCost and
--     EconomyScale).
--
-- Tested in tests/test_breedersPen.lua.

TCBreedersPen = {}

-- RL's own premium dealer's markup (RLDealerQualityModel's "premium" preset):
-- the breeder's a premium dealer for the day, the stock's what's hard to get.
TCBreedersPen.MARKUP = 1.30
TCBreedersPen.QUALITY = "premium"
TCBreedersPen.TRIES = 4
-- 188, 193: the breeders at a show at most (the showground's room decides
-- below it), and the most of one group. 199: 24 (was 16), with exhibitors
-- the showground's room is what decides.
TCBreedersPen.MAX_BREEDERS = 24
TCBreedersPen.MAX_PER_GROUP = 6
-- 193: how often a group's drawn against the others (the user's call;
-- any group not here DEFAULT_GROUP_WEIGHT's).
TCBreedersPen.GROUP_WEIGHTS = {
    COW = 4,
    SHEEP = 2,
    PIG = 1,
    HORSE = 1,
}
TCBreedersPen.DEFAULT_GROUP_WEIGHT = 1
-- 188: a breeder's stock by group (193; else by type): how many animals
-- (min to max, never more than their trailer takes, and never fewer than
-- the classes they show in); any other DEFAULT_STOCK's.
TCBreedersPen.STOCK = {
    COW = { min = 4, max = 6 },
    HORSE = { min = 3, max = 4 },
    SHEEP = { min = 5, max = 8 },
    PIG = { min = 4, max = 6 },
}
TCBreedersPen.DEFAULT_STOCK = { min = 4, max = 6 }
-- 188: a breeder's entries in each class they have stock for (min to max).
TCBreedersPen.ENTRIES_PER_CLASS = { 1, 2 }
-- Unscaled pounds.
TCBreedersPen.DELIVERY_FEE = 40
-- Metres from a breeder's pen a buyer's trailer counts as at the show.
TCBreedersPen.REACH = 40

-- What a player asks (TCBreederBuyEvent): to buy one animal.
TCBreedersPen.REQUEST = {
    BUY = 1,
}

-- The server's answer.
TCBreedersPen.ANSWER = {
    BOUGHT = 1,         -- value: what was paid
    SOLD = 2,           -- gone already (someone else's, or never there)
    CANT_AFFORD = 3,
    NO_ROOM = 4,        -- the place picked won't take it
    CLOSED = 5,         -- the pen isn't open now
    NO_PERMISSION = 6,  -- the player mayn't trade animals for their farm
    SICK = 7,           -- it's fallen sick since it was shown
    FAILED = 8,         -- RL couldn't move it
    ENTERED = 9,        -- 188: entered in a class not yet over
}

-- How many variants each line has (tc_breeder_<line>_<n>).
TCBreedersPen.LINES = {
    greet = 2,
    soldOut = 1,
    noRoom = 1,
    thinking = 1,
    bought = 2,
    sold = 1,
    cantAfford = 1,
    closed = 1,
    noPermission = 1,
    sick = 1,
    failed = 1,
    later = 2,
    -- 188.
    greetNoSale = 2,
    entered = 1,
    enteredHeld = 1,
    -- A class winner held for its type's champion.
    enteredChampion = 1,
    -- 199: an exhibitor's (nothing entered), with stock for sale and without.
    greetExhibit = 2,
    greetExhibitNoSale = 2,
}

TCBreedersPen.ANSWER_LINES = {
    [TCBreedersPen.ANSWER.BOUGHT] = "bought",
    [TCBreedersPen.ANSWER.SOLD] = "sold",
    [TCBreedersPen.ANSWER.CANT_AFFORD] = "cantAfford",
    [TCBreedersPen.ANSWER.NO_ROOM] = "noRoom",
    [TCBreedersPen.ANSWER.CLOSED] = "closed",
    [TCBreedersPen.ANSWER.NO_PERMISSION] = "noPermission",
    [TCBreedersPen.ANSWER.SICK] = "sick",
    [TCBreedersPen.ANSWER.FAILED] = "failed",
    [TCBreedersPen.ANSWER.ENTERED] = "enteredHeld",
}

-- The genetics shown at the stand, in order (productivity only where the
-- animal has it).
TCBreedersPen.GENETICS = { "quality", "health", "fertility", "metabolism", "productivity" }

function TCBreedersPen.getLineKey(line, variant)
    local count = TCBreedersPen.LINES[line] or 1
    return string.format("tc_breeder_%s_%d", line, math.max(1, math.min(count, variant or 1)))
end

-- The spare farm id for the breeder's trailers: the highest from maxFarms
-- down with no farm (farmExists(id) false), or nil when every one's taken.
function TCBreedersPen.pickFarmId(farmExists, maxFarms)
    for id = maxFarms or 8, 1, -1 do
        if not farmExists(id) then
            return id
        end
    end
    return nil
end

-- What the breeder asks for an animal RL values at value.
function TCBreedersPen.getPrice(value, markup)
    return math.floor((value or 0) * (markup or TCBreedersPen.MARKUP) + 0.5)
end

-- 188: an age in a band's prime (months), random(a, b) as math.random's:
-- from its primeFrom to its primeTo, inside the band.
function TCBreedersPen.rollPrimeAge(band, random)
    random = random or math.random
    local from = band.primeFrom or band.from or 0
    local to = band.primeTo or from
    if band.to ~= nil then
        to = math.min(to, band.to - 1)
    end
    from = math.max(from, band.from or from)
    if to < from then
        to = from
    end
    return random(from, to)
end

-- 188, 193: a group's stock (STOCK's by its group, else its type, else
-- DEFAULT_STOCK).
function TCBreedersPen.getStock(groupName, typeName)
    return TCBreedersPen.STOCK[groupName or ""] or TCBreedersPen.STOCK[typeName or ""] or TCBreedersPen.DEFAULT_STOCK
end

-- Up to n of a list at random, in a random order (a copy); random(n) as
-- math.random's.
local function pickSome(list, n, random)
    local pool = {}
    for i, item in ipairs(list) do
        pool[i] = item
    end
    local picked = {}
    while #picked < n and #pool > 0 do
        table.insert(picked, table.remove(pool, random(#pool)))
    end
    return picked
end

local function getWeight(groupName)
    return TCBreedersPen.GROUP_WEIGHTS[groupName] or TCBreedersPen.DEFAULT_GROUP_WEIGHT
end

-- A list in a weighted random order (each drawn by its weight from those
-- left); random(n) as math.random's.
local function weightedOrder(list, weightOf, random)
    local pool, order = {}, {}
    for i, item in ipairs(list) do
        pool[i] = item
    end
    while #pool > 0 do
        local total = 0
        for _, item in ipairs(pool) do
            total = total + weightOf(item)
        end
        local roll = random(total)
        local index = #pool
        for i, item in ipairs(pool) do
            roll = roll - weightOf(item)
            if roll <= 0 then
                index = i
                break
            end
        end
        table.insert(order, table.remove(pool, index))
    end
    return order
end

-- 193: a group's classes (pure): { { key, sex, band } } for each sex its
-- breeds have, by sex then age.
local function getGroupClasses(group, breeds)
    local hasSex = {}
    for _, breed in ipairs(breeds) do
        for _, sex in ipairs(TCShowClasses.SEXES) do
            if breed[sex] ~= nil then
                hasSex[sex] = true
            end
        end
    end
    local classes = {}
    for _, sex in ipairs(TCShowClasses.SEXES) do
        if hasSex[sex] then
            for _, band in ipairs(TCShowClasses.getGroupBands(group)) do
                table.insert(classes, { key = TCShowClasses.makeKey(group.name, sex, band.key), sex = sex, band = band })
            end
        end
    end
    return classes
end

-- 193 (pure): breeders' entries only in classes two or more of them have
-- entries in, and a group with one breeder left has none at all (its
-- breeder stays away). 199: an exhibitor (exhibitOnly) enters nothing and
-- always stays, and doesn't count towards a group's competitors. Changes
-- breeders; returns it, those gone left out.
function TCBreedersPen.trimToContested(breeders)
    local perGroup = {}
    for _, breeder in ipairs(breeders) do
        if not breeder.exhibitOnly then
            local group = breeder.group or breeder.typeName or ""
            perGroup[group] = (perGroup[group] or 0) + 1
        end
    end
    local kept = {}
    for _, breeder in ipairs(breeders) do
        if breeder.exhibitOnly then
            breeder.entries = {}
            table.insert(kept, breeder)
        elseif perGroup[breeder.group or breeder.typeName or ""] >= 2 then
            table.insert(kept, breeder)
        end
    end
    local inClass = {}
    for index, breeder in ipairs(kept) do
        for _, animalId in ipairs(breeder.entries or {}) do
            local animal = breeder.animals[animalId]
            if animal ~= nil and animal.classKey ~= nil then
                inClass[animal.classKey] = inClass[animal.classKey] or {}
                inClass[animal.classKey][index] = true
            end
        end
    end
    for _, breeder in ipairs(kept) do
        local entries = {}
        for _, animalId in ipairs(breeder.entries or {}) do
            local animal = breeder.animals[animalId]
            local count = 0
            for _ in pairs(animal ~= nil and inClass[animal.classKey] or {}) do
                count = count + 1
            end
            if count >= 2 then
                table.insert(entries, animalId)
            end
        end
        breeder.entries = entries
    end
    return kept
end

-- 188, 193: the show's breeders (pure; see the header). groups:
-- TCShowClasses.listGroups'; farmers: { { id } } who could come (the host
-- and anyone busy that day left out already); count: the pens at most;
-- random(n) and random(a, b) as math.random's; capacity(typeName, count)
-- (optional): how many of a type its breeder can bring (their trailer's
-- room), 0 when the type can't be brought at all; slots (optional): the
-- ring's slots the breeders' classes may take (each class one, each group's
-- champion one); makeVisitor() (optional): a visiting breeder ({ id = 0,
-- visitorName }) for a pen once farmers run out, none without it. Returns {
-- { farmerId, visitorName (a visitor's), typeName, group, breed, pen = {
-- length, depth }, animals = { { id, classKey, subTypeName, age, variation
-- } }, entries = { animal id, ... }, exhibitOnly (199: true for an
-- exhibitor, after the competitors) } }.
function TCBreedersPen.planBreeders(groups, farmers, count, random, capacity, slots, makeVisitor)
    random = random or math.random
    count = math.min(count or TCBreedersPen.MAX_BREEDERS, TCBreedersPen.MAX_BREEDERS)
    local budget = slots or math.huge
    -- The groups a breeder can bring, with the breeds they can.
    local usable = {}
    for _, group in ipairs(groups or {}) do
        if not TCShowClasses.EXCLUDED_TYPES[group.typeName or ""] and not TCShowClasses.EXCLUDED_GROUPS[group.name] and
                #(group.breeds or {}) > 0 then
            local stock = TCBreedersPen.getStock(group.name, group.typeName)
            if capacity == nil or (capacity(group.typeName, stock.max) or 0) > 0 then
                table.insert(usable, group)
            end
        end
    end
    local pool = pickSome(farmers or {}, #(farmers or {}), random)
    -- Whether n more breeders can come: farmers left, or visitors.
    local function canTake(n)
        return makeVisitor ~= nil or #pool >= n
    end
    -- Each group's breeders take its breeds in turn (shuffled), so they
    -- differ while there are breeds enough.
    local function nextBreed(shown)
        local breed = shown.breeds[(#shown.breeders) % #shown.breeds + 1]
        local farmer = #pool > 0 and table.remove(pool, 1) or makeVisitor()
        table.insert(shown.breeders, { farmer = farmer, breed = breed })
    end
    local shownGroups = {}
    local maxGroups = math.floor(count / 2)
    for _, group in ipairs(weightedOrder(usable, function(item) return getWeight(item.name) end, random)) do
        if #shownGroups >= maxGroups or not canTake(2) or budget < 1 then
            break
        end
        local shown = { group = group, breeds = pickSome(group.breeds, #group.breeds, random), breeders = {} }
        -- The classes both of its first two breeders' breeds show in.
        local first, second = shown.breeds[1], shown.breeds[2 % #shown.breeds + 1]
        local both = {}
        for _, class in ipairs(getGroupClasses(group, group.breeds)) do
            if first[class.sex] ~= nil and second[class.sex] ~= nil then
                table.insert(both, class)
            end
        end
        if #both > 0 then
            local take = #both
            if budget < take + (take >= 2 and 1 or 0) then
                take = budget >= 3 and budget - 1 or 1
            end
            local picked = {}
            for _, class in ipairs(pickSome(both, take, random)) do
                picked[class.key] = true
            end
            shown.classes = {}
            for _, class in ipairs(both) do
                if picked[class.key] then
                    table.insert(shown.classes, class)
                end
            end
            budget = budget - take - (take >= 2 and 1 or 0)
            nextBreed(shown)
            nextBreed(shown)
            table.insert(shownGroups, shown)
        end
    end
    -- The pens past two a group, by the groups' weights.
    local extra = count - 2 * #shownGroups
    while extra > 0 and canTake(1) do
        local open = {}
        for _, shown in ipairs(shownGroups) do
            if #shown.breeders < TCBreedersPen.MAX_PER_GROUP then
                table.insert(open, shown)
            end
        end
        if #open == 0 then
            break
        end
        nextBreed(weightedOrder(open, function(item) return getWeight(item.group.name) end, random)[1])
        extra = extra - 1
    end

    -- 199: the pens left to exhibitors, any group a breeder can bring, by
    -- the weights, MAX_PER_GROUP a group with its competitors; each
    -- group's breeds in turn (after its competitors').
    local exhibitors = {}
    local perGroup, breedsOf, turns = {}, {}, {}
    local taken = 0
    for _, shown in ipairs(shownGroups) do
        perGroup[shown.group.name] = #shown.breeders
        breedsOf[shown.group.name] = shown.breeds
        turns[shown.group.name] = #shown.breeders
        taken = taken + #shown.breeders
    end
    local left = count - taken
    while left > 0 and canTake(1) do
        local open = {}
        for _, group in ipairs(usable) do
            if (perGroup[group.name] or 0) < TCBreedersPen.MAX_PER_GROUP then
                table.insert(open, group)
            end
        end
        if #open == 0 then
            break
        end
        local group = weightedOrder(open, function(item) return getWeight(item.name) end, random)[1]
        breedsOf[group.name] = breedsOf[group.name] or pickSome(group.breeds, #group.breeds, random)
        local breeds = breedsOf[group.name]
        local breed = breeds[(turns[group.name] or 0) % #breeds + 1]
        turns[group.name] = (turns[group.name] or 0) + 1
        perGroup[group.name] = (perGroup[group.name] or 0) + 1
        local farmer = #pool > 0 and table.remove(pool, 1) or makeVisitor()
        table.insert(exhibitors, { group = group, breed = breed, farmer = farmer })
        left = left - 1
    end

    -- A breeder (nil with no stock): their animals spread over classes,
    -- entered in each (enter) or not (an exhibitor).
    local function makeBreeder(group, item, classes, enter)
        local stock = TCBreedersPen.getStock(group.name, group.typeName)
        local covered = {}
        for _, class in ipairs(classes) do
            if item.breed[class.sex] ~= nil then
                table.insert(covered, class)
            end
        end
        local n = math.max(random(stock.min, stock.max), #covered)
        if capacity ~= nil then
            n = math.min(n, capacity(group.typeName, n) or n)
        end
        if #covered == 0 or n <= 0 then
            return nil
        end
        local classesOf = pickSome(covered, #covered, random)
        local breeder = { farmerId = item.farmer.id, visitorName = item.farmer.visitorName,
            typeName = group.typeName, group = group.name,
            breed = item.breed.breed, animals = {}, entries = {} }
        local byClass, classOrder = {}, {}
        for id = 1, n do
            local class = classesOf[(id - 1) % #classesOf + 1]
            local animal = { id = id, classKey = class.key, subTypeName = item.breed[class.sex],
                age = TCBreedersPen.rollPrimeAge(class.band, random),
                variation = random(1, TCShowPens.MAX_VARIATION) }
            table.insert(breeder.animals, animal)
            if byClass[class.key] == nil then
                byClass[class.key] = {}
                table.insert(classOrder, class.key)
            end
            table.insert(byClass[class.key], animal)
        end
        if enter then
            local E = TCBreedersPen.ENTRIES_PER_CLASS
            for _, classKey in ipairs(classOrder) do
                local list = byClass[classKey]
                for _, animal in ipairs(pickSome(list, math.min(#list, random(E[1], E[2])), random)) do
                    table.insert(breeder.entries, animal.id)
                end
            end
            table.sort(breeder.entries)
        else
            breeder.exhibitOnly = true
        end
        breeder.pen = TCShowScene.getBreederPenSize(group.typeName, n)
        return breeder
    end

    local breeders = {}
    for _, shown in ipairs(shownGroups) do
        for _, item in ipairs(shown.breeders) do
            local breeder = makeBreeder(shown.group, item, shown.classes, true)
            if breeder ~= nil then
                table.insert(breeders, breeder)
            end
        end
    end
    for _, item in ipairs(exhibitors) do
        local breeder = makeBreeder(item.group, item, getGroupClasses(item.group, { item.breed }), false)
        if breeder ~= nil then
            table.insert(breeders, breeder)
        end
    end
    return TCBreedersPen.trimToContested(breeders)
end

-- The trailer model for a type: models { { xmlFilename, slots = { TYPE ->
-- count }, isBaseGame } }. The base game's first; of those, the fewest
-- slots that still take count animals, else the most there are. nil when
-- none takes the type.
function TCBreedersPen.pickTrailerModel(models, typeName, count)
    local best = nil
    local function better(model, slots)
        if best == nil then
            return true
        end
        if model.isBaseGame ~= best.model.isBaseGame then
            return model.isBaseGame == true
        end
        local fits, bestFits = slots >= count, best.slots >= count
        if fits ~= bestFits then
            return fits
        end
        if fits then
            return slots < best.slots
        end
        return slots > best.slots
    end
    for _, model in ipairs(models or {}) do
        local slots = model.slots ~= nil and model.slots[typeName] or nil
        if slots ~= nil and slots > 0 and better(model, slots) then
            best = { model = model, slots = slots }
        end
    end
    if best == nil then
        return nil, 0
    end
    return best.model, best.slots
end

-- The answer for a refusal from RL's API (its REASON strings, compared
-- through the api's own table).
function TCBreedersPen.getAnswerForReason(reasons, reason)
    reasons = reasons or {}
    if reason == reasons.ANIMAL_NOT_IN_SOURCE or reason == reasons.INVALID_ANIMAL then
        return TCBreedersPen.ANSWER.SOLD
    elseif reason == reasons.NOT_ENOUGH_SPACE or reason == reasons.ANIMAL_NOT_SUPPORTED or
            reason == reasons.WRONG_FARM or reason == reasons.INVALID_TARGET then
        return TCBreedersPen.ANSWER.NO_ROOM
    elseif reason == reasons.NOT_READY or reason == reasons.NOT_SERVER then
        return TCBreedersPen.ANSWER.CLOSED
    end
    return TCBreedersPen.ANSWER.FAILED
end

function TCBreedersPen.getAnswerLine(answer)
    return TCBreedersPen.ANSWER_LINES[answer]
end

-- 224: a breeder's trailer kept on its spot (issue #56: cow trailers came
-- out tipped and thrown, the cause unknown). The server checks each one
-- (BreedersPen:checkTrailers) SETTLE_MS after set-out and after a load,
-- and once an in-game hour while they're out; one out of place is put back
-- on its spot, and after MAX_SEAT_TRIES re-seats that don't hold it's
-- hidden (its animals stay in it: a missing trailer's no great loss, the
-- user's call). Metres; the up axis's y as 105's tipped trailer reads it.
TCBreedersPen.SEAT_TOLERANCE = 3
TCBreedersPen.SEAT_UPRIGHT_MIN_Y = 0.7
TCBreedersPen.SETTLE_MS = 10000
TCBreedersPen.MAX_SEAT_TRIES = 3

-- 224 (pure): whether a trailer's on its spot: its root within
-- SEAT_TOLERANCE of the spot across the ground and of the ground under it
-- (groundY) up or down, and its up axis up (upY) at SEAT_UPRIGHT_MIN_Y or
-- more. spot: TCShowScene.getBreederPens' trailer { x, z }.
function TCBreedersPen.isTrailerSeated(x, y, z, upY, groundY, spot)
    if x == nil or spot == nil then
        return false
    end
    local tolerance = TCBreedersPen.SEAT_TOLERANCE
    if (x - spot.x) ^ 2 + (z - spot.z) ^ 2 > tolerance * tolerance then
        return false
    end
    if groundY ~= nil and y ~= nil and math.abs(y - groundY) > tolerance then
        return false
    end
    return (upY or 1) >= TCBreedersPen.SEAT_UPRIGHT_MIN_Y
end
