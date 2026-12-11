-- The agricultural show's showground (165): the pure half of its dressing.
-- The showground is 164's rectangle, laid out as an open site (163's
-- AuctionSite:startOpen, TCAuctionLayout.layOutOpenRect): the entrance
-- space at the road end gets the shared dressing (TCAuctionScene: the car
-- park, food, toilets, bunting, bales) and the show's gate sign. This is
-- the rest, the arena, worked out from the same synced scene (no
-- math.random: picks come from the scene's seed through
-- TCAuctionScene.hash), so every machine lays out the same:
--
--   The ring: a rectangle of hurdles in the middle across, RING.start in
--     from the near cross aisle, with a gap in its near side to lead
--     stock in. Ringside spectators along its long sides.
--   The pens: a row of hurdle pens along one long side (v < 0), as long as
--     the ring, for the livestock classes (167): as many as the scene asks
--     for, one row at most (182, getPens). 182: an animal a pen (TCShowPens; 188: other farmers' single animals,
--     never a player's), shown there with its rosettes (layOutPens).
--   The stands: gazebos along the other side (v > 0), a couple of people
--     at each. 171: two of them are stalls (getStallStands: the trade
--     association's and the careers stand), each with a table at its front
--     and a stallholder behind it (layOut's stalls), the visitors stood
--     wider so a player can reach the table. 195: the careers stand's
--     candidates (layOut's candidates) scattered round its gazebo, beside
--     and behind the adviser (CANDIDATES). 205: the
--     first is the ball-throwing stall (layOutThrowStall): its table at the
--     front, buckets inside, the stallholder to one side and a chalkboard
--     beside it.
--   171's farmers' spots (layOut's mingles): the ringside places the
--     spectators didn't take, where farmers at the show stand.
--   182's results board: the auction's chalkboard with a RESULTS face, in
--     front of the ring's near side by its corner, facing the entrance.
--   The trailer lines: bays across the far end, past the ring and any
--     breeders' strips across it (the user's call: at the back, by the
--     far bunting's gap to drive in), where entrants park their livestock
--     trailers (167), the drop-off zone to the player. 182: one gravelled area (the bays
--     aren't marked), coned along its ends and its side facing the ring,
--     its back open to drive in, and a board past each end of the lines,
--     facing out along them (getDropOffSigns). A real livestock trailer
--     parked in an end bay as a cue (getDisplayTrailerSpots; the vehicle's
--     TCShowDisplayTrailer's).
--   188's breeders' pens (getAreas' breeders, getBreederPens): a group pen
--     each, sized for its breeder's stock (scene.breeders), their trailer
--     behind it, in strips: along each side past the small pens and the
--     stands, and across the far end between the cross aisle and the
--     trailer lines (only as many as the breeders need, the lines just
--     behind them), a lane in front of each strip (the first across the
--     far end has the cross aisle). As many as there's room for, in the scene's
--     order; the rest have none. The animals in their places in the pen
--     (getBreederAnimalSpots), hurdles round it, straw under it, a bale in
--     a corner, a couple of the crowd at its front.
--   188's ring: the class being judged in a line along it (getRingLine),
--     the judge walking the line (getJudgeSpot).
--   The crowd's walks (getWalkways): a lane down each side of the ring
--     (between it and the pens, and it and the stands) and a cross aisle
--     between the ring and the trailer lines; TCAuctionScene.getWalks adds
--     the near and far cross aisles as it does for any site.
--   The ploughing plots (169, getPlotFrames): 164's plots kept on the scene
--     (scene.plots), each facing across its row, away from the showground,
--     so its near edge is the one the crowd's side, with a peg at each
--     corner and a start peg just outside its near edge, left of the
--     middle (where a player takes the plot).
--   190's livestock steward (layOutLivestockDesk): a table and a
--     chalkboard just past an end of the trailer lines, facing out along
--     them, the steward behind the table as a stall's holder: where they
--     fit clear of the walks, the breeders' pens and the drop-off boards
--     (getLivestockDesk), else none.
--   189's ploughing match secretary (layOutPloughDesk): a table and a
--     chalkboard by the plots, at the scene's ploughDesk (picked by the
--     server from 164's plan, TCShowSite.pickRepSpot), the secretary
--     behind the table as a stall's holder.
--   192's sponsor's banners (layOutSponsorBanners): a tall banner with
--     the ploughing match sponsor's logo at each of the scene's banner
--     spots (picked by the server, TCShowSite.pickBannerSpots: beside the
--     secretary and at the ploughing ground's corners).
--   194's dealers' stands (getDealerStands): in the entrance space, not
--     the arena, as TCAuctionScene's blocks beside the gate's lane after
--     the food and the toilets (the car park has what's left), one a brand
--     of the scene's dealers, as many as fit. A tractor's place (the
--     server puts it there, ShowDealers), a sponsor banner either side of
--     it with the brand's logo (TCAuctionScene.layOut adds them), and the
--     dealer in front.
--   The ploughing match's onlookers (layOutPloughWatchers): a small group
--     at each of the scene's watcher spots (picked by the server,
--     TCShowSite.pickWatcherSpots: behind the plots), side by side facing
--     the plot, there only through the match (each spot's hours).
--   182's straw (layOutStraw): a bed under the row of pens, over the
--     bare ground round them (getPenGround), in tiles, and a straw bale in
--     a corner of each pen (layOutPenBales).
--   182's ring bales (layOutRingBales): a stack in each of the ring's
--     corners, its shape from the seed.
--   182's animals and rosettes in the pens (layOutPens): not in layOut,
--     since they come and go through the day (an animal in its pen while the
--     gates are open, a rosette once it's judged): TCAuctionProps
--     lays them out from ShowLivestock's synced pens as late props. 188: the
--     breeders' animals and rosettes and the class in the ring the same way
--     (ShowLivestock:getDisplay).
--
-- In the scene's frame: u along the showground (nearSign towards the
-- entrance), v across. "Depth" d is measured in from the arena's near
-- edge (the entrance space's inner edge, scene.nearEdge) towards the far
-- end. A prop is TCAuctionScene's { kind, x, z, yaw, width, length }.
-- Tested in tests/test_showScene.lua; TCAuctionProps loads the models.

TCShowScene = {}

-- The show's dressing (a scene's dressing: the show's KIND).
TCShowScene.DRESSING = "show"

-- Metres.
TCShowScene.EDGE = 1.5               -- kept clear of the showground's sides
TCShowScene.PANEL = 3                -- one hurdle (the model's panel length)
TCShowScene.RING = { start = 13, length = 36, width = 24, gatePanels = 1 }
-- The pens (182): as many as the scene asks for (scene.pens, the show's:
-- one an animal, ShowLivestock's), else `default`, in one row of at most
-- perRow (or as many as the ring's length takes; 188: ShowLivestock never
-- asks for more, the players' animals staying in their trailers).
-- A pen is one penHurdle a side (4 m: room for a cow, the user's call).
TCShowScene.PENS = { size = 4, default = 8, perRow = 12 }
-- 182: the bare ground under the pens (getPenGround) reaches this far past
-- their hurdles (metres), trodden round them.
TCShowScene.PEN_GROUND_MARGIN = 0.75
-- 182: the trailer lines' gravel (layOutGravel, the straw's way: tiles of
-- `tile`, genShowPropsI3d.py's GRAVEL, ragged round the outside) reaching
-- `margin` past the bays, over ground bared `groundMargin` past them
-- (getPenGround) so no grass comes up through it; and their cones, along
-- both ends and the side facing the ring about `coneSpacing` apart, the
-- back left open to drive in. Metres.
TCShowScene.GRAVEL = { tile = 4, margin = 1.0, groundMargin = 0.75, coneSpacing = 4 }
-- 182: the straw bed under the row of pens (layOutStraw): margin past the
-- hurdles (a little past the bare ground, so its ragged edge runs onto the
-- grass), and the tile's size (genShowPropsI3d.py's STRAW: each tile is
-- scaled a little to fit the bed exactly). Metres.
TCShowScene.STRAW = { margin = 1.0, tile = 2.75 }
-- 182: a straw bale in a corner of each pen (layOutPenBales), the
-- entrance's bale (TCAuctionScene's, its footprint: 1.2 m across its yaw).
-- Metres: in from the hurdles (clear of their feet), and the most it's
-- skewed (radians), so they don't all sit square.
TCShowScene.PEN_BALE = { width = 1.2, length = 0.5, inset = 0.3, skew = 0.05 }
-- 182: the stacks of bales at each end of the row of pens (layOutPenBales):
-- two side by side across the row's end, each 2 or 3 high, this far out
-- from the end hurdle (to the bale's middle, on the straw), this far apart
-- (middle to middle), each bale skewed up to `skew`.
TCShowScene.PEN_END_STACKS = { out = 0.65, apart = 1.35, minLevels = 2, maxLevels = 3, skew = 0.12 }
-- 182: a stack of bales in each corner of the ring (layOutRingBales, the
-- user's ask), its shape from the scene's seed: one column, two end to end
-- or two with one on top across them (RING_BALE_SHAPES), along the ring's
-- long side or its end. Metres: in from the hurdles' feet, end to end
-- (middle to middle), the most a column stands, each bale skewed up to
-- `skew`.
TCShowScene.RING_BALES = { inset = 0.3, apart = 1.3, maxLevels = 3, skew = 0.12 }
TCShowScene.RING_BALE_SHAPES = { "column", "pair", "pyramid" }
-- A straw (or 182's gravel) tile's faded sides (TCAuctionProps' setUp shows the model's
-- child numbered by their sum): its own -x, +x, -z, +z.
TCShowScene.STRAW_FADE = { minusX = 1, plusX = 2, minusZ = 4, plusZ = 8 }
-- 188: the breeders' pens (getAreas' breeders), each a group pen of its
-- breeder's stock with their trailer parked behind it, in strips: along
-- each side of the ring past the small pens and the stands, and across
-- the far end before the trailer lines, a crowd's lane in front of each.
-- Metres: lane (in front of a strip), gap (between pens along a strip),
-- trailerGap (a pen's back to its trailer's side), trailerLength and
-- trailerWidth (the room a trailer's given behind its pen; 193: it may
-- reach past its pen's ends, trailerApart from the next trailer),
-- holderOut (the breeder, out from the front) and holderAlong (along it, a
-- share of its length), inset (the animals' places in from the hurdles),
-- visitorsOut (the crowd's spots out from a pen's front), maxStrips (a
-- side's at most); 193: penDepth (hurdles, every pen), penMaxLength (the
-- longest a pen's front, hurdles).
TCShowScene.BREEDERS = { lane = 6, gap = 1, trailerGap = 1.5, trailerLength = 12, trailerWidth = 3.6,
    trailerApart = 1, holderOut = 1.2, holderAlong = 0.25, inset = 0.5, visitorsOut = 2, maxStrips = 3,
    penDepth = 2, penMaxLength = 6 }
-- 188: the room an animal's given in a breeder's pen (a square, metres),
-- by type; any other type DEFAULT_ANIMAL_CELL's.
TCShowScene.ANIMAL_CELL = { COW = 3.0, HORSE = 3.2, SHEEP = 1.8, GOAT = 1.8, PIG = 2.0 }
TCShowScene.DEFAULT_ANIMAL_CELL = 2.4
-- 188: the most an animal in a breeder's pen is turned from facing out
-- (radians, either way).
TCShowScene.ANIMAL_TURN = 0.6
-- 188: the class in the ring (getRingLine): a line of animals along the
-- ring, `v` across it (a second line at secondV past perLine), spacing
-- apart, margin in from its ends, all facing -v; the judge walks the line
-- at judgeV and stands back at judgeBackV to place them. Metres.
TCShowScene.RING_LINE = { spacing = 3, margin = 4, v = 2, secondV = 5.5, judgeV = -1.5, judgeBackV = -4 }
TCShowScene.STANDS = { spacing = 7, depth = 3.2, maxCount = 5 }
TCShowScene.TRAILER_LINES = { gap = 8, bayWidth = 5, bayLength = 16, maxBays = 8 }
-- The drop-off zone's parked trailer (getDisplayTrailerSpots) takes an end
-- bay only with at least this many.
TCShowScene.DISPLAY_TRAILER = { minBays = 2 }
TCShowScene.LANE_CLEARANCE = 1       -- a lane's edge from the hurdles and stands
-- 199: the lane down a side of the ring narrowed, RING_LANE_STEP at a time
-- to MIN_RING_LANE, where that lets a strip of breeders' pens fit past
-- the stands (or the small pens) on that side (getAreas).
TCShowScene.MIN_RING_LANE = 4
TCShowScene.RING_LANE_STEP = 2
TCShowScene.RINGSIDE = { spacing = 2.5, standoff = 1.0, share = 0.6 }

-- The sizes the show's props take on the ground (as TCAuctionScene.SIZES).
TCShowScene.SIZES = {
    hurdle = { width = 0.5, length = 3 },  -- its feet across
    penHurdle = { width = 0.5, length = 4 },  -- 182: a pen's
    stand = { width = 3.2, length = 3.2 },
    plotPeg = { width = 0.4, length = 0.4 },
    plotStartPeg = { width = 0.4, length = 0.4 },
    standTable = { width = 0.9, length = 2 },
    cone = { width = 0.4, length = 0.4 },
    -- 182: an animal in its pen (its footprint for the ground under it).
    penAnimal = { width = 1, length = 2.2 },
    -- 182: the drop-off zone's board (the site sign's).
    showDropOffSign = { width = 1.6, length = 0.3 },
    -- 182: the results board (the auction's chalkboard, TCAuctionScene.SIZES').
    board = { width = 1.4, length = 0.7 },
    -- 192: the sponsor's banner (its pole and the banner beside it).
    sponsorBanner = { width = 1.5, length = 0.3 },
    -- 205: a bucket at the ball-throwing stall (its rim's width).
    throwBucket = { width = 0.3, length = 0.3 },
}

-- 182: the results board, the auction's chalkboard (i3d/auctionBoard.i3d)
-- with its own face (`board`, the model's board06: not in
-- TCAuctionScene.BOARDS, which are the auction's). Static artwork only: the
-- results are in the Show tab. Metres: `out` in front of the ring's near
-- side, `inV` in from its +v corner, facing the entrance.
TCShowScene.RESULTS_BOARD = { board = 6, out = 1.5, inV = 2 }

-- 189: the ploughing match secretary's table by the plots (layOutPloughDesk,
-- at the scene's ploughDesk: TCShowSite.pickRepSpot's), metres along the
-- way the secretary faces: the table `tableOut` in front of them, and the
-- chalkboard (the model's board07, its own face) `boardOut` in front and
-- `boardSide` to one side, beside the table's end, both facing the way
-- they do (towards the showground).
TCShowScene.PLOUGH_DESK = { tableOut = 0.8, boardOut = 0.6, boardSide = 2.0, board = 7 }
-- 189: the secretary's stall role (TCShowStandsWorld's stalls).
TCShowScene.PLOUGH_DESK_ROLE = "plough"
-- 190: the livestock steward's table by the drop-off zone
-- (getLivestockDesk): just past an end of the trailer lines, `inD` in from
-- the lines' ring side (else their far side), `out` past the end's cones,
-- facing out along the lines. The table and chalkboard (the model's
-- board08) as the secretary's (PLOUGH_DESK's), the board towards the
-- lines' middle. `visitor`: room kept clear in front of the table;
-- `margin`: kept off the breeders' pens and trailers and the drop-off
-- boards.
TCShowScene.LIVESTOCK_DESK = { inD = 2.5, out = 1.2, board = 8, visitor = 1.5, margin = 0.5 }
TCShowScene.LIVESTOCK_DESK_ROLE = "livestock"

-- 182: the drop-off zone's boards (getDropOffSigns), metres: `out` past
-- each outermost line (clear of the end bay), or in the fallback `back`
-- short of the lines' near edge (between the cross aisle and the bays).
TCShowScene.DROP_OFF_SIGN = { out = 1.0, back = 0.5 }

-- 171: a stall, in from its gazebo's front edge (metres): the table and,
-- behind it, the stallholder. Its visitors stand this much further apart
-- than at another stand, so there's room at the table.
TCShowScene.STALL = { tableIn = 0.5, holderIn = 1.3, visitorSpread = 2.3 }
-- The stalls, in the order they're given stands. 205: the ball-throwing
-- stall last, on the first stand (getStallStands).
TCShowScene.STALL_ROLES = { "association", "careers", "throw" }
-- 205: the ball-throwing stall's role.
TCShowScene.THROW_ROLE = "throw"
-- 205: inside the ball-throwing stall's gazebo (layOutThrowStall), metres
-- `along` the row (d) from its middle and `in` from its front edge, as the
-- other stalls' table and holder (STALL). The stallholder stands to one
-- side behind the table, clear of the buckets. The throwing line is the
-- front table's front edge (lineIn). Three balls are put on the table at
-- `balls` (dropped from ballDrop above the table's ground, onto it). The
-- buckets stand on the gazebo's own trestle table at its back (raise: its
-- top, genAuctionPropsI3d.py's gazeboShapes; on the stand's ground: the
-- user's call, 2026-12-09, all on the table), two rows of three: the
-- front row worth 1, the back row 2, the middle one at the back 3. The
-- chalkboard (the model's board09: the price
-- and how to play) stands beside the gazebo towards the entrance, facing
-- the lane.
TCShowScene.THROW_STALL = {
    holderAlong = 1.15,
    holderIn = 1.3,
    lineIn = 0.05,
    balls = { along = { -0.3, 0, 0.3 }, ["in"] = 0.5 },
    ballDrop = 1.1,
    targets = {
        { points = 1, along = -0.5, ["in"] = 2.02, raise = 0.76, onStand = true },
        { points = 1, along = 0, ["in"] = 2.02, raise = 0.76, onStand = true },
        { points = 1, along = 0.5, ["in"] = 2.02, raise = 0.76, onStand = true },
        { points = 2, along = -0.5, ["in"] = 2.38, raise = 0.76, onStand = true },
        { points = 3, along = 0, ["in"] = 2.38, raise = 0.76, onStand = true },
        { points = 2, along = 0.5, ["in"] = 2.38, raise = 0.76, onStand = true },
    },
    boardAlong = -2.4,
    boardIn = 0.2,
    board = 9,
}
-- 195: the careers stand's candidates (layOut's candidates), a loose
-- scatter round the careers stand's own gazebo (the user's call: the
-- gazebos either side of it are ordinary stands again), one a place:
-- `along` the row (d) from its middle and `in` from its front edge
-- (metres), so beside it (clear of its poles, in the gap to the next
-- gazebo) or just behind its back (its own trestle table's inside), never
-- in front of the adviser's table. Each faces (faceAlong, faceIn), the
-- way along and in: the ones beside it the lane, the ones behind out past
-- its sides, where a visitor comes round. Each is moved up to `jitter`
-- either way and turned up to `turn` (radians), from the scene's seed.
TCShowScene.CANDIDATES = {
    places = {
        { along = -2.6, ["in"] = 1.2, faceAlong = 0, faceIn = -1 },
        { along = 2.5, ["in"] = 2.1, faceAlong = 0.3, faceIn = -1 },
        { along = -1.5, ["in"] = 4.0, faceAlong = -1, faceIn = -0.5 },
        { along = 1.2, ["in"] = 4.2, faceAlong = 1, faceIn = -0.3 },
    },
    jitter = 0.25,
    turn = 0.3,
}

-- 194: a dealer's stand in the entrance space (getDealerStands), one of
-- TCAuctionScene's blocks beside the gate's lane, `width` along it,
-- needing `depth` of the space. Metres: the tractor (the server's,
-- ShowDealers) nose in towards the arena, its middle `tractorBack` short
-- of the space's usable depth (its front `front` clear for the dealer and
-- the visitors); a sponsor banner either side of it, `bannerOut` from its
-- middle and `bannerForward` towards its nose, facing in; the dealer
-- `holderIn` short of the usable depth and `holderAlong` from the middle
-- towards the lane, facing in.
TCShowScene.DEALER = { width = 8.5, depth = 10, tractorBack = 6, bannerOut = 3.1, bannerForward = 1.0,
    holderIn = 1.2, holderAlong = 2.0 }
-- 194: the dealers' stall role (TCShowStandsWorld's stalls).
TCShowScene.DEALER_ROLE = "dealer"

-- 182: the rosettes on the pens' front hurdles, once judged (layOutPens). Metres: apart along the hurdle. A placing's
-- colour (TCAuctionProps.ROSETTE_FACES: the model's child shown); a
-- supreme champion's is CHAMPION.
TCShowScene.ROSETTE = { spacing = 0.6 }
TCShowScene.ROSETTE_COLOURS = { "first", "second", "third", "commended" }
TCShowScene.ROSETTE_CHAMPION = "champion"

-- 169: in a plot's own frame (u in from its near edge, v to its right),
-- metres: its start peg (outside the near edge, left of the middle).
TCShowScene.PLOT = { startPegU = -1.5, startPegV = -4 }

-- Standing spot categories (as TCAuctionScene.SPOT).
TCShowScene.SPOT = {
    RING = "ring",
    STAND = "stand",
    PLOUGH = "plough",
}

-- The ploughing match's onlookers (layOutPloughWatchers): minGroup to
-- maxGroup people a group, `spacing` apart side by side (metres, a little
-- jitter either way), at most perRow a row, the rest in a row `spacing`
-- behind, staggered by half a space so they see between; each comes within
-- `arrive` hours before the match starts (TCPloughMatch.START_HOUR) and
-- goes within `leave` hours after it ends (END_HOUR).
TCShowScene.PLOUGH_WATCHERS = { minGroup = 4, maxGroup = 8, perRow = 5, spacing = 0.9, jitter = 0.25,
    arrive = 0.5, leave = 0.5 }

function TCShowScene.isShowDressing(scene)
    return scene ~= nil and scene.dressing == TCShowScene.DRESSING
end

-- 194: the dealers' stands as TCAuctionScene's entrance blocks (pure): one
-- a brand of the scene's dealers, in order, on a show's scene with the
-- depth for them (usable: the entrance space's). Empty otherwise.
function TCShowScene.getDealerBlocks(scene, usable)
    local blocks = {}
    if not TCShowScene.isShowDressing(scene) or scene.dealers == nil or (usable or 0) < TCShowScene.DEALER.depth then
        return blocks
    end
    for i = 1, #scene.dealers do
        table.insert(blocks, { key = "dealer" .. i, width = TCShowScene.DEALER.width })
    end
    return blocks
end

-- 194: the dealers' stands the entrance space had room for (pure, every
-- machine, from the synced scene): { { index (in scene.dealers), brand,
-- x, z, yaw (the tractor's footprint's middle and heading), banners = {
-- { x, z, yaw }, { x, z, yaw } }, holder = { x, z, yaw } } }, in order.
-- plan: TCAuctionScene.getBlockPlan's (worked out if not given).
function TCShowScene.getDealerStands(scene, plan)
    local stands = {}
    if not TCShowScene.isShowDressing(scene) or scene.dealers == nil or #scene.dealers == 0 then
        return stands
    end
    plan = plan or TCAuctionScene.getBlockPlan(scene)
    if plan == nil then
        return stands
    end
    local D = TCShowScene.DEALER
    local frame, usable = plan.frame, plan.usable
    local inward = TCAuctionScene.getInwardYaw(scene, frame)
    local function at(d, side, a)
        local x, z = TCAuctionScene.toWorldAt(scene, frame, d, TCAuctionScene.sideV(side, a))
        return x, z
    end
    for index, brand in ipairs(scene.dealers) do
        local block = plan.blocks["dealer" .. index]
        if block ~= nil then
            local side, middle = block.side, block.from + D.width * 0.5
            local tractorD = usable - D.tractorBack
            local x, z = at(tractorD, side, middle)
            local stand = { index = index, brand = brand, x = x, z = z, yaw = inward, banners = {} }
            for _, out in ipairs({ -D.bannerOut, D.bannerOut }) do
                local bx, bz = at(tractorD + D.bannerForward, side, middle + out)
                table.insert(stand.banners, { x = bx, z = bz, yaw = inward })
            end
            local hx, hz = at(usable - D.holderIn, side, middle - D.holderAlong)
            stand.holder = { x = hx, z = hz, yaw = inward }
            table.insert(stands, stand)
        end
    end
    return stands
end

-- Geometry ---------------------------------------------------------------------------------

local function toWorld(scene, u, v)
    local cosA, sinA = math.cos(scene.angle), math.sin(scene.angle)
    return scene.cx + u * cosA - v * sinA, scene.cz + u * sinA + v * cosA
end

local function yawOf(scene, du, dv)
    local cosA, sinA = math.cos(scene.angle), math.sin(scene.angle)
    return math.atan2(du * cosA - dv * sinA, du * sinA + dv * cosA)
end

-- The arena's frame: u at depth d, the way in along u, its depth and half
-- width.
local function frameOf(scene)
    local inSign = -scene.nearSign
    return {
        inSign = inSign,
        depth = math.abs(scene.farEdge - scene.nearEdge),
        halfV = scene.halfV,
        uAt = function(d)
            return scene.nearEdge + inSign * d
        end,
    }
end

-- 193: how many animals of a type a pen holds (pure): its cells
-- (getBreederAnimalSpots') less the bale's corner. length, depth in
-- hurdles.
function TCShowScene.getBreederPenRoom(typeName, length, depth)
    local B = TCShowScene.BREEDERS
    local size = TCShowScene.PENS.size
    local cell = TCShowScene.ANIMAL_CELL[typeName or ""] or TCShowScene.DEFAULT_ANIMAL_CELL
    local cols = math.max(1, math.floor((length * size - 2 * B.inset) / cell))
    local rows = math.max(1, math.floor((depth * size - 2 * B.inset) / cell))
    return cols * rows > 1 and cols * rows - 1 or 1
end

-- 193: a breeder's pen for count animals of a type (pure): { length, depth
-- } in hurdles, the shortest front (2 hurdles at least) that holds them,
-- penMaxLength at most.
function TCShowScene.getBreederPenSize(typeName, count)
    local B = TCShowScene.BREEDERS
    local length = 2
    while length < B.penMaxLength and TCShowScene.getBreederPenRoom(typeName, length, B.penDepth) < (count or 0) do
        length = length + 1
    end
    return { length = length, depth = B.penDepth }
end

-- 188: a breeder's pen's size in metres: { length (along its front),
-- depth, unitLength (along its strip, room for its trailer too),
-- unitDepth (from its front to its trailer's far side) }.
function TCShowScene.getBreederUnitSize(entry)
    local B = TCShowScene.BREEDERS
    local size = TCShowScene.PENS.size
    local length, depth = (entry.length or 2) * size, (entry.depth or 2) * size
    local unitLength, unitDepth = length, depth
    if entry.trailer then
        unitLength = math.max(length, B.trailerLength)
        unitDepth = depth + B.trailerGap + B.trailerWidth
    end
    return { length = length, depth = depth, unitLength = unitLength, unitDepth = unitDepth }
end

-- 188: how deep the breeders' strips are (pure): the deepest pen with its
-- trailer, or nil with no breeders.
function TCShowScene.getBreederStripDepth(scene)
    local depth = nil
    for _, entry in ipairs(scene.breeders or {}) do
        depth = math.max(depth or 0, TCShowScene.getBreederUnitSize(entry).unitDepth)
    end
    return depth
end

-- 188: the breeders' strips and their pens (pure, part of getAreas). The
-- strips: along each side of the ring (side -1 the pens' side, 1 the
-- stands'), the first just past what's beside the ring there (a lane
-- between, or the ring's own lane with nothing there), each further one a
-- lane further out, past the cross aisle only beside the trailer lines
-- when there are strips across the far end; and farCount across the far
-- end (side 0) from farFrom, the first's lane the cross aisle, each
-- further one a lane further back, the trailer lines (lines) behind them.
-- All as deep as the deepest pen. They're filled in tiers (both sides'
-- first strips, then the far end's first, then the sides' second, ...), a
-- breeder taking the tier's strip with the most room left that takes its
-- pen, in the scene's order; one with room nowhere isn't placed. Returns
-- units (a breeder's index -> { index, strip, side, pen = { dFrom, dTo,
-- vFrom, vTo }, facing = { d, v } (out of its front), front (d or v of its
-- front), alongD (its front runs along d), trailer = { d, v } or nil,
-- holder = { d, v }, size (getBreederUnitSize) }) and the strips used ({
-- side, front, back, from, to, laneD or laneV, ownLane }).
local function placeBreeders(scene, frame, areas, leftOuter, rightOuter, leftRoom, rightRoom, lines, farCount,
        farFrom)
    local breeders = scene.breeders
    if breeders == nil or #breeders == 0 then
        return {}, {}
    end
    local B = TCShowScene.BREEDERS
    local edge = TCShowScene.EDGE
    local minV, maxV = -frame.halfV + edge, frame.halfV - edge
    local ring = areas.ring
    local depth = 0
    local sizes = {}
    for i, entry in ipairs(breeders) do
        sizes[i] = TCShowScene.getBreederUnitSize(entry)
        depth = math.max(depth, sizes[i].unitDepth)
    end
    local sideEnd = lines ~= nil and lines.dTo or frame.depth - 1
    -- A side's strip stops either side of the cross aisle past the ring,
    -- which runs on out to the showground's edges; past it, with strips
    -- across the far end, only beside the trailer lines.
    local clearance = TCShowScene.LANE_CLEARANCE
    local crossFrom = areas.crossD - areas.crossHalf - clearance
    local crossTo = areas.crossD + areas.crossHalf + clearance
    if farCount > 0 and lines ~= nil then
        crossTo = lines.dFrom
    end
    local strips = {}
    local function addSide(side, firstFront, ownFirst)
        local front, own = firstFront, ownFirst
        for k = 1, B.maxStrips do
            -- side -1 faces +v (its back further -v); side 1 faces -v.
            local back = side < 0 and front - depth or front + depth
            if back < minV - 0.001 or back > maxV + 0.001 then
                break
            end
            for _, segment in ipairs({ { ring.dFrom, math.min(sideEnd, crossFrom) }, { crossTo, sideEnd } }) do
                if segment[2] > segment[1] then
                    table.insert(strips, { side = side, front = front, back = back, from = segment[1],
                        to = segment[2], used = 0, tier = 2 * k - 1, ownLane = own, order = #strips + 1 })
                end
            end
            front = side < 0 and back - B.lane or back + B.lane
            own = true
        end
    end
    if leftOuter ~= nil then
        addSide(-1, leftOuter - B.lane, true)
    else
        addSide(-1, ring.vFrom - leftRoom, false)
    end
    if rightOuter ~= nil then
        addSide(1, rightOuter + B.lane, true)
    else
        addSide(1, ring.vTo + rightRoom, false)
    end
    local front = farFrom
    for k = 1, farCount do
        local back = front + depth
        if back > frame.depth + 0.001 then
            break
        end
        table.insert(strips, { side = 0, front = front, back = back, from = minV, to = maxV, used = 0,
            tier = 2 * k, ownLane = k > 1, order = #strips + 1 })
        front = back + B.lane
    end
    table.sort(strips, function(a, b)
        if a.tier ~= b.tier then
            return a.tier < b.tier
        end
        return a.order < b.order
    end)

    -- 193: where a pen starts along a strip, or nil when it won't fit: past
    -- the last pen (a gap between) and its trailer (centred behind it, may
    -- reach past its ends) past the last trailer, both inside the strip.
    local function fitStart(strip, size, hasTrailer)
        local penLength = size.length
        local overhang = hasTrailer and (B.trailerLength - penLength) * 0.5 or 0
        local start = strip.from + math.max(0, overhang)
        if strip.penEnd ~= nil then
            start = math.max(start, strip.penEnd + B.gap)
        end
        if hasTrailer and strip.trailerEnd ~= nil then
            start = math.max(start, strip.trailerEnd + B.trailerApart + overhang)
        end
        if start + penLength + math.max(0, overhang) > strip.to + 0.001 then
            return nil
        end
        return start
    end

    local units = {}
    for index, entry in ipairs(breeders) do
        local size = sizes[index]
        local hasTrailer = entry.trailer == true
        local best, bestStart = nil, nil
        local tier = nil
        for _, strip in ipairs(strips) do
            if tier ~= nil and strip.tier ~= tier then
                break
            end
            local start = fitStart(strip, size, hasTrailer)
            if start ~= nil then
                local left = strip.to - start
                if best == nil or left > best.to - bestStart + 0.001 then
                    best, bestStart = strip, start
                end
                tier = strip.tier
            end
        end
        if best ~= nil then
            local penFrom = bestStart
            local middle = penFrom + size.length * 0.5
            best.penEnd = penFrom + size.length
            if hasTrailer then
                best.trailerEnd = math.max(best.trailerEnd or -math.huge, middle + B.trailerLength * 0.5)
            end
            best.used = math.max(best.penEnd, best.trailerEnd or best.penEnd) - best.from
            best.hasUnits = true
            local unit = { index = index, strip = best, side = best.side, size = size, front = best.front }
            local holderAlong = penFrom + size.length * B.holderAlong
            local trailerOff = size.depth + B.trailerGap + B.trailerWidth * 0.5
            if best.side ~= 0 then
                local out = -best.side
                unit.alongD = true
                unit.facing = { d = 0, v = out }
                unit.pen = { dFrom = penFrom, dTo = penFrom + size.length,
                    vFrom = out > 0 and best.front - size.depth or best.front,
                    vTo = out > 0 and best.front or best.front + size.depth }
                unit.holder = { d = holderAlong, v = best.front + out * B.holderOut }
                if entry.trailer then
                    unit.trailer = { d = middle, v = best.front - out * trailerOff }
                end
            else
                unit.alongD = false
                unit.facing = { d = -1, v = 0 }
                unit.pen = { dFrom = best.front, dTo = best.front + size.depth, vFrom = penFrom,
                    vTo = penFrom + size.length }
                unit.holder = { d = best.front - B.holderOut, v = holderAlong }
                if entry.trailer then
                    unit.trailer = { d = best.front + trailerOff, v = middle }
                end
            end
            units[index] = unit
        end
    end
    local used = {}
    for _, strip in ipairs(strips) do
        if strip.hasUnits then
            if strip.side ~= 0 then
                strip.laneV = strip.front - strip.side * B.lane * 0.5
            else
                strip.laneD = strip.front - B.lane * 0.5
            end
            table.insert(used, strip)
        end
    end
    return units, used
end

-- Where everything goes (pure), in depth d and across v: {
--   ring = { dFrom, dTo, vFrom, vTo },
--   pens = { dFrom, vFrom, vTo, count, size } or nil,
--   stands = { { d, v } },
--   lines = { dFrom, dTo, vFrom, bayWidth, count } or nil,
--   lanes = { { v, halfWidth } } (along d, the ring's sides),
--   crossD, crossHalf (the aisle between the ring and the lines),
--   breeders = { [index] = unit } (188: placeBreeders', a breeder of the
--     scene's with no room left out), breederStrips (the strips used),
-- }, or nil when the arena's too small for the ring.
function TCShowScene.getAreas(scene)
    if scene == nil or scene.nearEdge == nil or scene.farEdge == nil or scene.halfV == nil then
        return nil
    end
    local frame = frameOf(scene)
    local R = TCShowScene.RING
    local edge = TCShowScene.EDGE
    local halfV = frame.halfV
    if frame.depth < R.start + R.length + 2 or halfV - edge < R.width * 0.5 + 2 then
        return nil
    end
    local areas = {
        ring = { dFrom = R.start, dTo = R.start + R.length, vFrom = -R.width * 0.5, vTo = R.width * 0.5 },
        stands = {},
        lanes = {},
    }
    local ring = areas.ring
    local aisleHalf = (scene.aisleWidth or 10) * 0.5
    local clearance = TCShowScene.LANE_CLEARANCE

    -- The pens and the stands sit just past the lane each side of the ring
    -- (182: on a wide showground, against its edges, they were a long walk
    -- from it), the spare width outside them. A narrow one holds them in
    -- from its edges, the lane taking what's left.
    local P = TCShowScene.PENS
    local S = TCShowScene.STANDS
    local B = TCShowScene.BREEDERS
    local wanted = scene.pens or P.default
    local perRow = math.min(P.perRow, math.floor(R.length / P.size))
    local penCount = math.min(perRow, wanted)

    -- 199: each side's lane as wide as the aisle, or narrowed (to
    -- MIN_RING_LANE) where that lets a strip of breeders' pens fit past
    -- what's beside the ring there: the widest that does (the full lane
    -- where none does, or with no breeders).
    local stripDepth = TCShowScene.getBreederStripDepth(scene)
    local fullLane = 2 * aisleHalf
    local function pickLane(fits)
        if stripDepth == nil then
            return fullLane
        end
        local width = fullLane
        while width >= TCShowScene.MIN_RING_LANE - 0.001 do
            if fits(width + 2 * clearance) then
                return width
            end
            width = width - TCShowScene.RING_LANE_STEP
        end
        return fullLane
    end
    local leftRoom = pickLane(function(room)
        local front = ring.vFrom - room
        if penCount >= 1 then
            front = front - P.size - B.lane
        end
        return front - stripDepth >= -halfV + edge - 0.001
    end) + 2 * clearance
    local rightRoom = pickLane(function(room)
        return ring.vTo + room + S.depth + B.lane + stripDepth <= halfV - edge + 0.001
    end) + 2 * clearance

    -- The pens: along the -v side.
    local minRoom = 2 * clearance + 2
    local penOuter = math.max(-halfV + edge, ring.vFrom - leftRoom - P.size)
    local penInner = penOuter + P.size
    local leftInner = -halfV + edge
    local leftOuter = nil
    if penCount >= 1 and ring.vFrom - penInner >= minRoom then
        areas.pens = { dFrom = ring.dFrom, vFrom = penOuter, vTo = penInner, count = penCount, size = P.size }
        leftInner = penInner
        leftOuter = penOuter
    end

    -- The stands: along the +v side.
    local standInner = math.min(halfV - edge - S.depth, ring.vTo + rightRoom)
    local rightInner = halfV - edge
    local rightOuter = nil
    if standInner - ring.vTo >= 2 * clearance + 2 then
        local count = math.min(S.maxCount, math.floor(R.length / S.spacing))
        for i = 1, count do
            table.insert(areas.stands, { d = ring.dFrom + (i - 0.5) * S.spacing, v = standInner + S.depth * 0.5 })
        end
        rightInner = standInner
        rightOuter = standInner + S.depth
    end

    -- The trailer lines past the ring, with a cross aisle between, and
    -- (188) the breeders' pens. The lines at the back, behind as few strips
    -- across the far end as take the most breeders (none if the sides take
    -- them all), so trailers drive in through the far bunting's gap. A
    -- side with nothing beside the ring has its first strip against the
    -- ring's lane, so the lane stops there.
    local L = TCShowScene.TRAILER_LINES
    areas.crossD = ring.dTo + L.gap * 0.5
    areas.crossHalf = math.min(aisleHalf, L.gap * 0.5 - clearance)
    -- The far end's first strip clear of the lanes' ends at the cross aisle
    -- (the lines may come closer: their gravel's walked on).
    local farFrom = math.max(ring.dTo + L.gap, areas.crossD + aisleHalf + clearance)
    local bays = math.min(L.maxBays, math.floor((2 * (halfV - edge)) / L.bayWidth))
    local best = nil
    for farCount = 0, stripDepth ~= nil and B.maxStrips or 0 do
        local linesFrom = farCount > 0 and farFrom + farCount * (stripDepth + B.lane) or ring.dTo + L.gap
        local lines = nil
        if linesFrom + L.bayLength <= frame.depth and bays >= 1 then
            lines = { dFrom = linesFrom, dTo = linesFrom + L.bayLength, vFrom = -bays * L.bayWidth * 0.5,
                bayWidth = L.bayWidth, count = bays }
        end
        if farCount > 0 and lines == nil then
            break
        end
        local units, strips = placeBreeders(scene, frame, areas, leftOuter, rightOuter, leftRoom, rightRoom, lines,
            farCount, farFrom)
        local placed = 0
        for _ in pairs(units) do
            placed = placed + 1
        end
        if best == nil or placed > best.placed then
            best = { placed = placed, lines = lines, units = units, strips = strips }
        end
        if placed == #(scene.breeders or {}) then
            break
        end
    end
    areas.lines, areas.breeders, areas.breederStrips = best.lines, best.units, best.strips
    for _, strip in ipairs(areas.breederStrips) do
        if not strip.ownLane and strip.side ~= 0 then
            if strip.side < 0 then
                leftInner = strip.front
            else
                rightInner = strip.front
            end
        end
    end

    -- A lane down each side of the ring, as wide as there's room for.
    for _, side in ipairs({ { leftInner, ring.vFrom }, { ring.vTo, rightInner } }) do
        local from, to = math.min(side[1], side[2]), math.max(side[1], side[2])
        local half = math.min(aisleHalf, (to - from) * 0.5 - clearance)
        if half >= 1 then
            table.insert(areas.lanes, { v = (from + to) * 0.5, halfWidth = half })
        end
    end
    return areas
end

-- 188: the scene's breeders' pens (pure), in the world: a list as long as
-- the scene's breeders, each { index, x, z (the pen's middle), yaw (facing
-- out of its front), placed (false: no room for it, and nothing else set),
-- holder = { x, z, yaw (facing out) }, trailer = { x, z, yaw (along its
-- strip) } or nil, length, depth (the pen's, metres) }. Empty for a scene
-- that isn't the show's.
function TCShowScene.getBreederPens(scene)
    local list = {}
    local areas = TCShowScene.isShowDressing(scene) and TCShowScene.getAreas(scene) or nil
    if areas == nil then
        return list
    end
    local frame = frameOf(scene)
    for index = 1, #(scene.breeders or {}) do
        local unit = areas.breeders[index]
        if unit == nil then
            table.insert(list, { index = index, placed = false })
        else
            local pen = unit.pen
            local x, z = toWorld(scene, frame.uAt((pen.dFrom + pen.dTo) * 0.5), (pen.vFrom + pen.vTo) * 0.5)
            local yaw = yawOf(scene, frame.inSign * unit.facing.d, unit.facing.v)
            local hx, hz = toWorld(scene, frame.uAt(unit.holder.d), unit.holder.v)
            local item = { index = index, placed = true, x = x, z = z, yaw = yaw, holder = { x = hx, z = hz, yaw = yaw },
                length = unit.size.length, depth = unit.size.depth }
            if unit.trailer ~= nil then
                local tx, tz = toWorld(scene, frame.uAt(unit.trailer.d), unit.trailer.v)
                local alongYaw = unit.alongD and yawOf(scene, frame.inSign, 0) or yawOf(scene, 0, 1)
                item.trailer = { x = tx, z = tz, yaw = alongYaw }
            end
            table.insert(list, item)
        end
    end
    return list
end

-- 188: how many of the scene's breeders have a pen (pure).
function TCShowScene.countBreederPens(scene)
    local count = 0
    for _, pen in ipairs(TCShowScene.getBreederPens(scene)) do
        if pen.placed then
            count = count + 1
        end
    end
    return count
end

-- 188: the places for a breeder's animals in their pen (pure): a grid of
-- cells (ANIMAL_CELL's for its type) inside its hurdles, one corner's left
-- for its straw bale, the rest in an order from the scene's seed, so
-- animal id n always has the nth. Returns { { x, z, yaw } } and the bale's
-- corner cell { x, z, yaw (along the front) }, or an empty list.
function TCShowScene.getBreederAnimalSpots(scene, index)
    local areas = TCShowScene.isShowDressing(scene) and TCShowScene.getAreas(scene) or nil
    local unit = areas ~= nil and areas.breeders[index] or nil
    if unit == nil then
        return {}, nil
    end
    local entry = scene.breeders[index]
    local cell = TCShowScene.ANIMAL_CELL[entry.typeName or ""] or TCShowScene.DEFAULT_ANIMAL_CELL
    local B = TCShowScene.BREEDERS
    local frame = frameOf(scene)
    local seed = scene.seed or 0
    local pen = unit.pen
    local dSpan, vSpan = pen.dTo - pen.dFrom - 2 * B.inset, pen.vTo - pen.vFrom - 2 * B.inset
    local cols, rows = math.max(1, math.floor(dSpan / cell)), math.max(1, math.floor(vSpan / cell))
    local stepD, stepV = dSpan / cols, vSpan / rows
    local cells = {}
    for i = 1, cols do
        for j = 1, rows do
            table.insert(cells, { i = i, j = j, d = pen.dFrom + B.inset + (i - 0.5) * stepD,
                v = pen.vFrom + B.inset + (j - 0.5) * stepV })
        end
    end
    -- The bale's corner: one of the four, from the seed.
    local corner = math.floor(TCAuctionScene.hash(seed, 88, index) * 4) % 4
    local baleI = (corner % 2 == 0) and 1 or cols
    local baleJ = (corner < 2) and 1 or rows
    local bale, rest = nil, {}
    local facingYaw = yawOf(scene, frame.inSign * unit.facing.d, unit.facing.v)
    local alongYaw = unit.alongD and yawOf(scene, frame.inSign, 0) or yawOf(scene, 0, 1)
    for _, c in ipairs(cells) do
        if bale == nil and c.i == baleI and c.j == baleJ and #cells > 1 then
            local x, z = toWorld(scene, frame.uAt(c.d), c.v)
            bale = { x = x, z = z, yaw = alongYaw }
        else
            table.insert(rest, c)
        end
    end
    for k, c in ipairs(rest) do
        c.order = TCAuctionScene.hash(seed, 89, index, k)
    end
    table.sort(rest, function(a, b)
        if a.order ~= b.order then
            return a.order < b.order
        end
        return a.i * 100 + a.j < b.i * 100 + b.j
    end)
    local spots = {}
    for k, c in ipairs(rest) do
        local x, z = toWorld(scene, frame.uAt(c.d), c.v)
        local turn = (TCAuctionScene.hash(seed, 90, index, k) - 0.5) * 2 * TCShowScene.ANIMAL_TURN
        table.insert(spots, { x = x, z = z, yaw = facingYaw + turn })
    end
    return spots, bale
end

-- 188: the class in the ring (pure): count animals in a line along the
-- ring's middle (a second line behind past what one holds), from the
-- entrance end, all facing -v. Returns { { x, z, yaw } }.
function TCShowScene.getRingLine(scene, count)
    local spots = {}
    local areas = TCShowScene.isShowDressing(scene) and TCShowScene.getAreas(scene) or nil
    if areas == nil or (count or 0) < 1 then
        return spots
    end
    local frame = frameOf(scene)
    local L = TCShowScene.RING_LINE
    local ring = areas.ring
    local span = ring.dTo - ring.dFrom - 2 * L.margin
    local perLine = math.max(1, math.floor(span / L.spacing) + 1)
    local middle = (ring.dFrom + ring.dTo) * 0.5
    local yaw = yawOf(scene, 0, -1)
    local placed = 0
    for line = 1, 2 do
        local n = math.min(perLine, count - placed)
        if n <= 0 then
            break
        end
        local v = line == 1 and L.v or L.secondV
        for i = 1, n do
            local d = middle + (i - (n + 1) * 0.5) * L.spacing
            local x, z = toWorld(scene, frame.uAt(d), v)
            table.insert(spots, { x = x, z = z, yaw = yaw })
        end
        placed = placed + n
    end
    return spots
end

-- 188: where the judge stands (pure): walking the line (progress 0-1
-- through it: in front of each animal in turn, facing it), or once they're
-- placing them (placed), stood back facing the line's middle. { x, z, yaw }
-- or nil with no ring.
function TCShowScene.getJudgeSpot(scene, count, progress, placed)
    local areas = TCShowScene.isShowDressing(scene) and TCShowScene.getAreas(scene) or nil
    if areas == nil then
        return nil
    end
    local frame = frameOf(scene)
    local L = TCShowScene.RING_LINE
    local ring = areas.ring
    local middle = (ring.dFrom + ring.dTo) * 0.5
    local yaw = yawOf(scene, 0, 1)
    local n = math.max(1, math.min(count or 1, math.floor((ring.dTo - ring.dFrom - 2 * L.margin) / L.spacing) + 1))
    if placed then
        local x, z = toWorld(scene, frame.uAt(middle), L.judgeBackV)
        return { x = x, z = z, yaw = yaw }
    end
    local step = math.min(n, math.floor(math.max(0, progress or 0) * n) + 1)
    local d = middle + (step - (n + 1) * 0.5) * L.spacing
    local x, z = toWorld(scene, frame.uAt(d), L.judgeV)
    return { x = x, z = z, yaw = yaw }
end

-- The trailer line bay (1 to count, across v) a world point is in, or nil
-- outside the lines (166: a trailer's root node).
function TCShowScene.findBay(scene, x, z)
    local areas = TCShowScene.getAreas(scene)
    local lines = areas ~= nil and areas.lines or nil
    if lines == nil then
        return nil
    end
    local cosA, sinA = math.cos(scene.angle), math.sin(scene.angle)
    local dx, dz = x - scene.cx, z - scene.cz
    local u, v = dx * cosA + dz * sinA, -dx * sinA + dz * cosA
    local d = (u - scene.nearEdge) * frameOf(scene).inSign
    if d < lines.dFrom or d > lines.dTo then
        return nil
    end
    local bay = math.floor((v - lines.vFrom) / lines.bayWidth) + 1
    if bay < 1 or bay > lines.count then
        return nil
    end
    return bay
end

-- The drop-off zone's parked trailer (TCShowDisplayTrailer), a cue for
-- where entrants' trailers go (pure): its spots in the order they're tried,
-- each { bay, x, z, yaw }: in the middle of an end bay, nose to the ring
-- (as if driven in at the open back and unhitched), the end from the
-- scene's seed first, then the other. Empty for a scene that isn't the
-- show's or with fewer than DISPLAY_TRAILER.minBays bays (one's always
-- left for the players).
function TCShowScene.getDisplayTrailerSpots(scene)
    local spots = {}
    local areas = TCShowScene.isShowDressing(scene) and TCShowScene.getAreas(scene) or nil
    local lines = areas ~= nil and areas.lines or nil
    if lines == nil or lines.count < TCShowScene.DISPLAY_TRAILER.minBays then
        return spots
    end
    local frame = frameOf(scene)
    local d = (lines.dFrom + lines.dTo) * 0.5
    local yaw = yawOf(scene, -frame.inSign, 0)
    local bays = { 1, lines.count }
    if TCAuctionScene.hash(scene.seed or 0, 193) >= 0.5 then
        bays = { lines.count, 1 }
    end
    for _, bay in ipairs(bays) do
        local x, z = toWorld(scene, frame.uAt(d), lines.vFrom + (bay - 0.5) * lines.bayWidth)
        table.insert(spots, { bay = bay, x = x, z = z, yaw = yaw })
    end
    return spots
end

-- The crowd's walks on the showground (pure): the lanes beside the ring,
-- from the near cross aisle to the aisle past the ring, and that aisle
-- across. Returns walkways { x1, z1, x2, z2, halfWidth } (TCAuctionScene.
-- getWalks trims each one's far end by half the end aisle, so they're
-- drawn that much longer).
function TCShowScene.getWalkways(scene)
    local walkways = {}
    local areas = TCShowScene.getAreas(scene)
    if areas == nil then
        return walkways
    end
    local frame = frameOf(scene)
    local trim = (scene.endAisle or 0) * 0.5
    local aisleHalf = (scene.aisleWidth or 10) * 0.5
    local function add(u1, v1, u2, v2, halfWidth)
        local x1, z1 = toWorld(scene, u1, v1)
        local x2, z2 = toWorld(scene, u2, v2)
        table.insert(walkways, { x1 = x1, z1 = z1, x2 = x2, z2 = z2, halfWidth = halfWidth })
    end
    for _, lane in ipairs(areas.lanes) do
        add(frame.uAt(-aisleHalf), lane.v, frame.uAt(areas.crossD + trim), lane.v, lane.halfWidth)
    end
    if areas.crossHalf >= 1 then
        local reach = frame.halfV - TCShowScene.EDGE
        add(frame.uAt(areas.crossD), -reach, frame.uAt(areas.crossD), reach + trim, areas.crossHalf)
    end
    -- 188: the lane in front of each strip of breeders' pens: a side's
    -- from the near aisle to the far end's first strip's lane (or the far
    -- aisle), the far end's across the showground.
    local half = TCShowScene.BREEDERS.lane * 0.5 - TCShowScene.LANE_CLEARANCE
    local farLaneD = nil
    for _, strip in ipairs(areas.breederStrips or {}) do
        if strip.side == 0 and (farLaneD == nil or strip.laneD < farLaneD) then
            farLaneD = strip.laneD
        end
    end
    local drawn = {}
    for _, strip in ipairs(areas.breederStrips or {}) do
        -- A side's strip's two halves (either side of the cross aisle)
        -- share one lane.
        local laneKey = strip.side ~= 0 and string.format("%d:%.3f", strip.side, strip.laneV) or
            string.format("far:%.3f", strip.laneD)
        if strip.ownLane and half >= 1 and not drawn[laneKey] then
            drawn[laneKey] = true
            if strip.side ~= 0 then
                add(frame.uAt(-aisleHalf), strip.laneV, frame.uAt((farLaneD or frame.depth) + trim), strip.laneV, half)
            else
                local reach = frame.halfV - TCShowScene.EDGE
                add(frame.uAt(strip.laneD), -reach, frame.uAt(strip.laneD), reach + trim, half)
            end
        end
    end
    return walkways
end

-- The ploughing plots (169) ------------------------------------------------------------------

-- A point in a plot's frame (u in from its near edge, v to its right) in
-- the world (TCPloughScore.toWorld's frame).
function TCShowScene.plotToWorld(frame, u, v)
    return frame.x + u * frame.dirX + v * frame.dirZ, frame.z + u * frame.dirZ - v * frame.dirX
end

-- Each of the scene's plots as a frame (pure), numbered in the scene's
-- order: { number, x, z (its near edge's middle), dirX, dirZ (facing in),
-- size, cx, cz (its middle) }. Every plot faces the same way: across their
-- row, away from the showground's middle (the scene's). 197: in a block of
-- two rows, the row's direction is the first plot's to the last in its
-- row (plot.row; a plot without one, from before, is in the first's), so
-- every plot faces across both rows. Empty for a scene with none.
function TCShowScene.getPlotFrames(scene)
    local plots = scene ~= nil and scene.plots or nil
    local frames = {}
    if plots == nil or #plots == 0 then
        return frames
    end
    local first, last = plots[1], plots[1]
    for _, plot in ipairs(plots) do
        if plot.row == first.row then
            last = plot
        end
    end
    local ax, az = last.cx - first.cx, last.cz - first.cz
    local length = math.sqrt(ax * ax + az * az)
    if length < 0.001 then
        ax, az = math.cos(first.angle or 0), math.sin(first.angle or 0)
    else
        ax, az = ax / length, az / length
    end
    -- Across the row, away from the showground.
    local fx, fz = -az, ax
    local mx, mz = 0, 0
    for _, plot in ipairs(plots) do
        mx, mz = mx + plot.cx, mz + plot.cz
    end
    mx, mz = mx / #plots, mz / #plots
    if (mx - (scene.cx or 0)) * fx + (mz - (scene.cz or 0)) * fz < 0 then
        fx, fz = -fx, -fz
    end
    for i, plot in ipairs(plots) do
        local half = plot.half or 0
        table.insert(frames, {
            number = i,
            x = plot.cx - fx * half,
            z = plot.cz - fz * half,
            dirX = fx,
            dirZ = fz,
            size = 2 * half,
            cx = plot.cx,
            cz = plot.cz,
        })
    end
    return frames
end

-- A plot's start peg in the world (pure).
function TCShowScene.getStartPeg(frame)
    return TCShowScene.plotToWorld(frame, TCShowScene.PLOT.startPegU, TCShowScene.PLOT.startPegV)
end

-- The plots' pegs (pure): one at each corner, and the start peg, facing
-- in. Added to result.props.
function TCShowScene.layOutPlots(scene, result)
    for _, frame in ipairs(TCShowScene.getPlotFrames(scene)) do
        local yaw = math.atan2(frame.dirX, frame.dirZ)
        local half = frame.size * 0.5
        for _, corner in ipairs({ { 0, -half }, { frame.size, -half }, { frame.size, half }, { 0, half } }) do
            local x, z = TCShowScene.plotToWorld(frame, corner[1], corner[2])
            local size = TCShowScene.SIZES.plotPeg
            table.insert(result.props, { kind = "plotPeg", x = x, z = z, yaw = yaw, width = size.width,
                length = size.length, plot = frame.number })
        end
        local x, z = TCShowScene.getStartPeg(frame)
        local size = TCShowScene.SIZES.plotStartPeg
        table.insert(result.props, { kind = "plotStartPeg", x = x, z = z, yaw = yaw, width = size.width,
            length = size.length, plot = frame.number })
    end
end

-- 189: the ploughing match secretary's table (pure), at the scene's
-- ploughDesk if it has one: the table and the chalkboard added to
-- result.props, and the secretary to result.stalls (role PLOUGH_DESK_ROLE),
-- so they're a stallholder as 171's are.
function TCShowScene.layOutPloughDesk(scene, result)
    local desk = scene ~= nil and scene.ploughDesk or nil
    if desk == nil then
        return
    end
    local fx, fz = math.sin(desk.yaw), math.cos(desk.yaw)
    TCShowScene.addDesk(result, TCShowScene.PLOUGH_DESK_ROLE, desk.x, desk.z, desk.yaw, fz, -fx,
        TCShowScene.PLOUGH_DESK.board)
end

-- 192: the ploughing match sponsor's banners (pure): one at each of the
-- scene's banner spots, facing its way, carrying the sponsor's brand (a
-- BrandManager name) for its logo. Added to result.props.
function TCShowScene.layOutSponsorBanners(scene, result)
    local sponsor = scene ~= nil and scene.sponsor or nil
    if sponsor == nil or sponsor.brand == nil then
        return
    end
    local size = TCShowScene.SIZES.sponsorBanner
    for _, banner in ipairs(sponsor.banners or {}) do
        table.insert(result.props, { kind = "sponsorBanner", x = banner.x, z = banner.z, yaw = banner.yaw,
            width = size.width, length = size.length, brand = sponsor.brand })
    end
end

-- The ploughing match's onlookers (pure): a group at each of the scene's
-- watcher spots, side by side across its facing (a bigger group in two
-- rows), all facing its way. Added to result.spots (category SPOT.PLOUGH, a group a spot), each
-- with its hours { from, to } (the crowd has them there only then), all
-- from the scene's seed, so every machine has the same.
function TCShowScene.layOutPloughWatchers(scene, result)
    local W = TCShowScene.PLOUGH_WATCHERS
    local seed = scene ~= nil and scene.seed or 0
    for i, spot in ipairs(scene ~= nil and scene.ploughWatchers or {}) do
        local count = W.minGroup + math.floor(TCAuctionScene.hash(seed, 93, i) * (W.maxGroup - W.minGroup + 1))
        local front = math.min(count, W.perRow)
        local fx, fz = math.sin(spot.yaw), math.cos(spot.yaw)
        for p = 1, count do
            -- Place k of a row of n, centred; the back row half a space over.
            local k, n, back, stagger = p, front, 0, 0
            if p > front then
                k, n, back, stagger = p - front, count - front, W.spacing, W.spacing * 0.5
            end
            local side = (k - (n + 1) * 0.5) * W.spacing + stagger +
                (TCAuctionScene.hash(seed, 94, i, p) - 0.5) * W.jitter
            local out = -back + (TCAuctionScene.hash(seed, 95, i, p) - 0.5) * W.jitter
            local from = TCPloughMatch.START_HOUR - W.arrive * TCAuctionScene.hash(seed, 96, i, p)
            local to = TCPloughMatch.END_HOUR + W.leave * TCAuctionScene.hash(seed, 97, i, p)
            table.insert(result.spots, { x = spot.x + fz * side + fx * out, z = spot.z - fx * side + fz * out,
                yaw = spot.yaw, category = TCShowScene.SPOT.PLOUGH, group = 2000 + i,
                hours = { from = from, to = to } })
        end
    end
end

-- A stallholder's table and chalkboard (pure; 189's and 190's): the person
-- at (x, z) facing yaw, the table PLOUGH_DESK.tableOut in front of them,
-- the chalkboard (the model's board `board`) PLOUGH_DESK.boardOut in front
-- and boardSide towards (sideX, sideZ) (a unit vector across their
-- facing), both facing their way. The person goes in result.stalls as role.
function TCShowScene.addDesk(result, role, x, z, yaw, sideX, sideZ, board)
    local D = TCShowScene.PLOUGH_DESK
    local fx, fz = math.sin(yaw), math.cos(yaw)
    local function add(kind, out, side, extra)
        local size = TCShowScene.SIZES[kind]
        local prop = { kind = kind, x = x + fx * out + sideX * side, z = z + fz * out + sideZ * side,
            yaw = yaw, width = size.width, length = size.length }
        for key, value in pairs(extra or {}) do
            prop[key] = value
        end
        table.insert(result.props, prop)
    end
    add("standTable", D.tableOut, 0, { stall = role })
    add("board", D.boardOut, D.boardSide, { board = board })
    table.insert(result.stalls, { role = role, x = x, z = z, yaw = yaw })
end

-- 190: where the livestock steward stands by the drop-off zone (pure), in
-- the arena's frame: { d, v, faceV (their facing along v: out from the
-- lines' end), boardD (the way along d their board stands) }, or nil (no
-- trailer lines, or no room). Tried at each end of the lines, by their
-- ring side first, then their far side; the first with the table, board,
-- the steward and room for a visitor inside the showground and clear of
-- the crowd's walks, the breeders' pens and trailers, and the drop-off
-- boards.
function TCShowScene.getLivestockDesk(scene, areas)
    areas = areas or TCShowScene.getAreas(scene)
    local lines = areas ~= nil and areas.lines or nil
    if lines == nil then
        return nil
    end
    local L = TCShowScene.LIVESTOCK_DESK
    local D = TCShowScene.PLOUGH_DESK
    local B = TCShowScene.BREEDERS
    local frame = frameOf(scene)
    local reach = frame.halfV - TCShowScene.EDGE
    local vTo = lines.vFrom + lines.count * lines.bayWidth
    local walkways = TCShowScene.getWalkways(scene)
    local margin = L.margin
    -- Keep-out boxes in (d, v): { dFrom, dTo, vFrom, vTo }.
    local boxes = {}
    for _, unit in pairs(areas.breeders or {}) do
        local pen = unit.pen
        table.insert(boxes, { pen.dFrom - margin, pen.dTo + margin, pen.vFrom - margin, pen.vTo + margin })
        if unit.trailer ~= nil then
            local halfD = (unit.alongD and B.trailerLength or B.trailerWidth) * 0.5 + margin
            local halfV = (unit.alongD and B.trailerWidth or B.trailerLength) * 0.5 + margin
            table.insert(boxes, { unit.trailer.d - halfD, unit.trailer.d + halfD, unit.trailer.v - halfV,
                unit.trailer.v + halfV })
        end
    end
    local sign = TCShowScene.SIZES.showDropOffSign
    for _, board in ipairs(TCShowScene.getDropOffSigns(scene, areas)) do
        local halfD = (board.faceV ~= nil and sign.width or sign.length) * 0.5 + margin
        local halfV = (board.faceV ~= nil and sign.length or sign.width) * 0.5 + margin
        table.insert(boxes, { board.d - halfD, board.d + halfD, board.v - halfV, board.v + halfV })
    end
    local function isClear(d, v)
        if math.abs(v) > reach + 0.001 or d < 0 or d > frame.depth then
            return false
        end
        for _, box in ipairs(boxes) do
            if d > box[1] and d < box[2] and v > box[3] and v < box[4] then
                return false
            end
        end
        local x, z = toWorld(scene, frame.uAt(d), v)
        for _, walkway in ipairs(walkways) do
            local dx, dz = walkway.x2 - walkway.x1, walkway.z2 - walkway.z1
            local lengthSq = math.max(dx * dx + dz * dz, 0.0001)
            local t = math.max(0, math.min(1, ((x - walkway.x1) * dx + (z - walkway.z1) * dz) / lengthSq))
            local px, pz = walkway.x1 + dx * t, walkway.z1 + dz * t
            if (x - px) ^ 2 + (z - pz) ^ 2 < walkway.halfWidth ^ 2 then
                return false
            end
        end
        return true
    end
    local tableHalf = TCShowScene.SIZES.standTable.length * 0.5
    local boardHalf = TCShowScene.SIZES.board.width * 0.5
    local ends = { { v = lines.vFrom - L.out, faceV = -1 }, { v = vTo + L.out, faceV = 1 } }
    local alongs = { { d = lines.dFrom + L.inD, boardD = 1 }, { d = lines.dTo - L.inD, boardD = -1 } }
    for _, side in ipairs(ends) do
        for _, along in ipairs(alongs) do
            local d, v, f = along.d, side.v, side.faceV
            local tableV = v + f * D.tableOut
            local boardD, boardV = d + along.boardD * D.boardSide, v + f * D.boardOut
            local points = {
                { d, v },
                { d - tableHalf, tableV }, { d + tableHalf, tableV },
                { d - tableHalf, tableV + f * 0.5 }, { d + tableHalf, tableV + f * 0.5 },
                { boardD - boardHalf, boardV }, { boardD + boardHalf, boardV },
                { d, tableV + f * (0.5 + L.visitor) },
            }
            local clear = true
            for _, point in ipairs(points) do
                if not isClear(point[1], point[2]) then
                    clear = false
                    break
                end
            end
            if clear then
                return { d = d, v = v, faceV = f, boardD = along.boardD }
            end
        end
    end
    return nil
end

-- 190: the livestock steward's table and board (pure), at getLivestockDesk.
function TCShowScene.layOutLivestockDesk(scene, areas, result)
    local desk = TCShowScene.getLivestockDesk(scene, areas)
    if desk == nil then
        return
    end
    local frame = frameOf(scene)
    local x, z = toWorld(scene, frame.uAt(desk.d), desk.v)
    local x2, z2 = toWorld(scene, frame.uAt(desk.d + desk.boardD), desk.v)
    TCShowScene.addDesk(result, TCShowScene.LIVESTOCK_DESK_ROLE, x, z, yawOf(scene, 0, desk.faceV), x2 - x, z2 - z,
        TCShowScene.LIVESTOCK_DESK.board)
end

-- 182: where the drop-off zone's boards stand (pure): a list of { d, v,
-- faceV } (empty with no trailer lines). One past each end of the lines,
-- halfway along the bays, facing out along the lines (faceV -1 or 1: the
-- user's call, so they're read coming up to the lines from either side),
-- each only inside the showground and clear of the crowd's walkways. With
-- room at neither end, one at the mouth of the middle line (between two
-- bays, not in either), facing the ring (faceV nil).
function TCShowScene.getDropOffSigns(scene, areas)
    areas = areas or TCShowScene.getAreas(scene)
    local lines = areas ~= nil and areas.lines or nil
    if lines == nil then
        return {}
    end
    local S = TCShowScene.DROP_OFF_SIGN
    local size = TCShowScene.SIZES.showDropOffSign
    local frame = frameOf(scene)
    local reach = scene.halfV - TCShowScene.EDGE
    local vTo = lines.vFrom + lines.count * lines.bayWidth
    local walkways = TCShowScene.getWalkways(scene)
    -- Facing along v, the board's thickness (its footprint's length) is
    -- across v.
    local function isClear(d, v, yaw)
        if math.abs(v) + size.length * 0.5 > reach + 0.001 then
            return false
        end
        local x, z = toWorld(scene, frame.uAt(d), v)
        local corners = TCAuctionLayout.getFootprintCorners(x, z, yaw, size.width, size.length)
        for _, point in ipairs(corners) do
            for _, walkway in ipairs(walkways) do
                local dx, dz = walkway.x2 - walkway.x1, walkway.z2 - walkway.z1
                local lengthSq = math.max(dx * dx + dz * dz, 0.0001)
                local t = math.max(0, math.min(1, ((point.x - walkway.x1) * dx + (point.z - walkway.z1) * dz) / lengthSq))
                local px, pz = walkway.x1 + dx * t, walkway.z1 + dz * t
                if (point.x - px) ^ 2 + (point.z - pz) ^ 2 < walkway.halfWidth ^ 2 then
                    return false
                end
            end
        end
        return true
    end
    local signs = {}
    local middle = (lines.dFrom + lines.dTo) * 0.5
    for _, spot in ipairs({ { d = middle, v = lines.vFrom - S.out, faceV = -1 },
        { d = middle, v = vTo + S.out, faceV = 1 } }) do
        if isClear(spot.d, spot.v, yawOf(scene, 0, spot.faceV)) then
            table.insert(signs, spot)
        end
    end
    if #signs == 0 then
        table.insert(signs, { d = lines.dFrom - S.back, v = lines.vFrom + math.floor(lines.count / 2) * lines.bayWidth })
    end
    return signs
end

-- 171: which of count stands (by their index along the row) are stalls
-- (pure): role -> index. The second and fourth of four or more, so they're
-- spread down the row, else the first ones; a role with no stand left is
-- missing. 205: the ball-throwing stall on the first of four or more,
-- none with fewer.
function TCShowScene.getStallStands(count)
    local indices = count >= 4 and { 2, 4, 1 } or { 1, 2 }
    local stalls = {}
    for i, role in ipairs(TCShowScene.STALL_ROLES) do
        local index = indices[i]
        if index ~= nil and index <= count then
            stalls[role] = index
        end
    end
    return stalls
end

-- 182: each pen (pure), numbered as ShowLivestock's pens are: from the
-- entrance end. { number, x, z (its middle), yaw (facing out of its front,
-- +v), frontX, frontZ (its front hurdle's middle) }. Empty with no pens.
function TCShowScene.getPens(scene)
    local list = {}
    local areas = TCShowScene.isShowDressing(scene) and TCShowScene.getAreas(scene) or nil
    local pens = areas ~= nil and areas.pens or nil
    if pens == nil then
        return list
    end
    local frame = frameOf(scene)
    for i = 1, pens.count do
        local u = frame.uAt(pens.dFrom + (i - 0.5) * pens.size)
        local x, z = toWorld(scene, u, (pens.vFrom + pens.vTo) * 0.5)
        local frontX, frontZ = toWorld(scene, u, pens.vTo)
        table.insert(list, { number = i, x = x, z = z, yaw = yawOf(scene, 0, 1), frontX = frontX, frontZ = frontZ })
    end
    return list
end

-- 182: the ground under the pens (pure), bare and trodden so no grass
-- grows up through the straw: a rectangle round the row (and 188: round
-- each breeder's pen), PEN_GROUND_MARGIN past its
-- hurdles all round; and the trailer lines', round the bays
-- (GRAVEL.groundMargin past them), so none comes up through their gravel. Each { { x, z } x 4 } (its corners in turn). Empty with no pens
-- or lines.
function TCShowScene.getPenGround(scene)
    local list = {}
    local areas = TCShowScene.isShowDressing(scene) and TCShowScene.getAreas(scene) or nil
    if areas == nil then
        return list
    end
    local frame = frameOf(scene)
    local margin = TCShowScene.PEN_GROUND_MARGIN
    local function add(dFrom, dTo, vFrom, vTo)
        local corners = {}
        for _, corner in ipairs({ { dFrom, vFrom }, { dTo, vFrom }, { dTo, vTo }, { dFrom, vTo } }) do
            local x, z = toWorld(scene, frame.uAt(corner[1]), corner[2])
            table.insert(corners, { x = x, z = z })
        end
        table.insert(list, corners)
    end
    local pens = areas.pens
    if pens ~= nil then
        add(pens.dFrom - margin, pens.dFrom + pens.count * pens.size + margin, pens.vFrom - margin,
            pens.vTo + margin)
    end
    -- 188: each breeder's pen.
    for _, unit in ipairs(TCShowScene.listBreederUnits(scene, areas)) do
        local pen = unit.pen
        add(pen.dFrom - margin, pen.dTo + margin, pen.vFrom - margin, pen.vTo + margin)
    end
    local lines = areas.lines
    if lines ~= nil then
        local m = TCShowScene.GRAVEL.groundMargin
        add(lines.dFrom - m, lines.dTo + m, lines.vFrom - m, lines.vFrom + lines.count * lines.bayWidth + m)
    end
    return list
end

-- 182: the pens' animals and rosettes (pure), from ShowLivestock's synced
-- pens (pens[number] = { present, subTypeName, age, variation, placing,
-- champion }). In each pen with its animal there: the animal, posed, in its
-- middle facing out of the front (an `animal` prop: subTypeName, age,
-- variation), and once judged its rosettes along its front hurdle on the
-- outside, the champion's first, from the entrance end. A rosette has the
-- hurdle's footprint (so it sits at the hurdle's height on a slope), turned
-- to face out, offsetX along it. Every prop has a `key` naming what it
-- shows, so the props can be swapped one by one as the pens change. A pen
-- past the scene's (no room) is left out.
--
-- 188, extra (optional): { inRing = { [pen number] = true } (a player's
-- animal in the ring, not in its pen), breeders = { [index] = { animals =
-- { { id, subTypeName, age, variation } } (those in their pen now),
-- rosettes = { colour, ... } (on its front, in order) } }, ring = { { look:
-- subTypeName, age, variation } } (the class in the ring, in line order) }.
-- A breeder's animal stands at its id's place in their pen
-- (getBreederAnimalSpots), their rosettes along its front from its start.
function TCShowScene.layOutPens(scene, pens, extra)
    local props = {}
    if pens == nil then
        return props
    end
    extra = extra or {}
    local places = TCShowScene.getPens(scene)
    local frame = frameOf(scene)
    local animalSize = TCShowScene.SIZES.penAnimal
    local footprint = TCShowScene.SIZES.penHurdle
    local spacing = TCShowScene.ROSETTE.spacing
    local inRing = extra.inRing or {}
    TCShowScene.layOutBreederAnimals(scene, extra.breeders, props)
    TCShowScene.layOutRing(scene, extra.ring, props)
    for number, pen in ipairs(pens) do
        local place = places[number]
        if place ~= nil and pen.present and pen.subTypeName ~= nil then
            -- 188: in the ring for its class, its rosettes staying on the pen.
            if not inRing[number] then
                table.insert(props, { kind = "animal", x = place.x, z = place.z, yaw = place.yaw,
                    width = animalSize.width, length = animalSize.length, pen = number,
                    subTypeName = pen.subTypeName, age = pen.age or 0, variation = pen.variation or 1,
                    key = string.format("animal:%d:%s:%d:%d", number, pen.subTypeName, pen.age or 0,
                        pen.variation or 1) })
            end
            local colours = {}
            if pen.champion then
                table.insert(colours, TCShowScene.ROSETTE_CHAMPION)
            end
            local colour = pen.placing ~= nil and TCShowScene.ROSETTE_COLOURS[pen.placing] or nil
            if colour ~= nil then
                table.insert(colours, colour)
            end
            for slot, rosette in ipairs(colours) do
                -- Along d from the entrance end; the model's x is along u
                -- (the pens face +v).
                local dOffset = (slot - (#colours + 1) * 0.5) * spacing
                table.insert(props, { kind = "rosette", x = place.frontX, z = place.frontZ, yaw = place.yaw,
                    width = footprint.length, length = footprint.width,
                    offsetX = frame.inSign * dOffset, rosette = rosette, pen = number,
                    key = string.format("rosette:%d:%d:%s", number, slot, rosette) })
            end
        end
    end
    return props
end

-- 188: the breeders' animals in their pens and their rosettes (pure; see
-- layOutPens' extra.breeders). Added to props.
function TCShowScene.layOutBreederAnimals(scene, breeders, props)
    if breeders == nil then
        return
    end
    local areas = TCShowScene.isShowDressing(scene) and TCShowScene.getAreas(scene) or nil
    if areas == nil then
        return
    end
    local frame = frameOf(scene)
    local animalSize = TCShowScene.SIZES.penAnimal
    local footprint = TCShowScene.SIZES.penHurdle
    local spacing = TCShowScene.ROSETTE.spacing
    local panel = footprint.length
    local cosA, sinA = math.cos(scene.angle), math.sin(scene.angle)
    for index = 1, #(scene.breeders or {}) do
        local unit = areas.breeders[index]
        local shown = breeders[index]
        if unit ~= nil and shown ~= nil then
            local spots = TCShowScene.getBreederAnimalSpots(scene, index)
            for _, animal in ipairs(shown.animals or {}) do
                local spot = animal.id ~= nil and spots[animal.id] or nil
                if spot ~= nil and animal.subTypeName ~= nil then
                    table.insert(props, { kind = "animal", x = spot.x, z = spot.z, yaw = spot.yaw,
                        width = animalSize.width, length = animalSize.length, breeder = index,
                        subTypeName = animal.subTypeName, age = animal.age or 0, variation = animal.variation or 1,
                        key = string.format("breeder:%d:%d:%s:%d:%d", index, animal.id, animal.subTypeName,
                            animal.age or 0, animal.variation or 1) })
                end
            end
            -- The rosettes on the front's hurdles, from its start along it.
            local pen = unit.pen
            local yaw = yawOf(scene, frame.inSign * unit.facing.d, unit.facing.v)
            local fx, fz = math.cos(yaw), -math.sin(yaw)    -- the model's +x in the world
            local length = unit.size.length
            for slot, rosette in ipairs(shown.rosettes or {}) do
                local along = slot * spacing
                if along >= length then
                    break
                end
                local hurdle = math.floor(along / panel)
                local centre = (hurdle + 0.5) * panel
                local d, v
                local ad, av
                if unit.alongD then
                    d, v = pen.dFrom + centre, unit.front
                    ad, av = 1, 0
                else
                    d, v = unit.front, pen.vFrom + centre
                    ad, av = 0, 1
                end
                local x, z = toWorld(scene, frame.uAt(d), v)
                -- Along the front in the world, and so along the model's x.
                local du = frame.inSign * ad
                local wx, wz = du * cosA - av * sinA, du * sinA + av * cosA
                table.insert(props, { kind = "rosette", x = x, z = z, yaw = yaw, width = footprint.length,
                    length = footprint.width, offsetX = (along - centre) * (wx * fx + wz * fz), rosette = rosette,
                    breeder = index, key = string.format("breederRosette:%d:%d:%s", index, slot, rosette) })
            end
        end
    end
end

-- 188: the class in the ring (pure): each animal at its place in the line
-- (getRingLine), in order. Added to props.
function TCShowScene.layOutRing(scene, ring, props)
    if ring == nil or #ring == 0 then
        return
    end
    local animalSize = TCShowScene.SIZES.penAnimal
    for i, spot in ipairs(TCShowScene.getRingLine(scene, #ring)) do
        local animal = ring[i]
        if animal ~= nil and animal.subTypeName ~= nil then
            table.insert(props, { kind = "animal", x = spot.x, z = spot.z, yaw = spot.yaw, width = animalSize.width,
                length = animalSize.length, ring = i, subTypeName = animal.subTypeName, age = animal.age or 0,
                variation = animal.variation or 1, key = string.format("ring:%d:%s:%d:%d", i, animal.subTypeName,
                    animal.age or 0, animal.variation or 1) })
        end
    end
end

-- 182: the straw beds (pure), one under the row of pens (and 188: each
-- breeder's pen), STRAW.margin past its hurdles, laid in tiles (penStraw
-- props, each scaled by scaleX, scaleZ to fit). A tile fades (its ragged
-- edge) only on the bed's outer sides; inside, tiles meet with none, so
-- the bed's one piece. A tile's model +z is towards the
-- entrance (-d), so its +x is +v or -v as the scene runs (place's right
-- of its forward). Added to result.props.
-- One straw bed (pure): the rectangle dFrom..dTo, vFrom..vTo in tiles,
-- each side faded (ragged) where fades says ({ dFrom, dTo, vFrom, vTo },
-- true for faded). Added to result.props.
local function layOutBed(scene, frame, result, dFrom, dTo, vFrom, vTo, fades, kind)
    kind = kind or "penStraw"
    local S = kind == "linesGravel" and TCShowScene.GRAVEL or TCShowScene.STRAW
    local F = TCShowScene.STRAW_FADE
    -- Model +z towards the entrance: -d, which is u's -inSign. Its +x
    -- (place's right: forward (fx, fz) turned to (fz, -fx)) is then +v
    -- when inSign is 1, -v when it's -1.
    local yaw = yawOf(scene, -frame.inSign, 0)
    local vFromBit, vToBit = F.minusX, F.plusX
    if frame.inSign < 0 then
        vFromBit, vToBit = F.plusX, F.minusX
    end
    local nD = math.max(1, math.floor((dTo - dFrom) / S.tile + 0.5))
    local nV = math.max(1, math.floor((vTo - vFrom) / S.tile + 0.5))
    local stepD, stepV = (dTo - dFrom) / nD, (vTo - vFrom) / nV
    for i = 1, nD do
        for j = 1, nV do
            local fade = 0
            if i == 1 and fades.dFrom then
                fade = fade + F.plusZ      -- the entrance end, -d
            end
            if i == nD and fades.dTo then
                fade = fade + F.minusZ
            end
            if j == 1 and fades.vFrom then
                fade = fade + vFromBit
            end
            if j == nV and fades.vTo then
                fade = fade + vToBit
            end
            local x, z = toWorld(scene, frame.uAt(dFrom + (i - 0.5) * stepD), vFrom + (j - 0.5) * stepV)
            table.insert(result.props, { kind = kind, x = x, z = z, yaw = yaw, width = stepV,
                length = stepD, scaleX = stepV / S.tile, scaleZ = stepD / S.tile, fade = fade })
        end
    end
end

function TCShowScene.layOutStraw(scene, result)
    local areas = TCShowScene.getAreas(scene)
    if areas == nil then
        return
    end
    local frame = frameOf(scene)
    local margin = TCShowScene.STRAW.margin
    local pens = areas.pens
    if pens ~= nil then
        layOutBed(scene, frame, result, pens.dFrom - margin, pens.dFrom + pens.count * pens.size + margin,
            pens.vFrom - margin, pens.vTo + margin, { dFrom = true, dTo = true, vFrom = true, vTo = true })
    end
    -- 188: a bed under each breeder's pen, ragged all round.
    for _, unit in ipairs(TCShowScene.listBreederUnits(scene, areas)) do
        local pen = unit.pen
        layOutBed(scene, frame, result, pen.dFrom - margin, pen.dTo + margin, pen.vFrom - margin, pen.vTo + margin,
            { dFrom = true, dTo = true, vFrom = true, vTo = true })
    end
end

-- 182: the trailer lines' gravel (pure): one bed of linesGravel tiles over
-- the bays, GRAVEL.margin past them, ragged all round. Added to
-- result.props.
function TCShowScene.layOutGravel(scene, result)
    local areas = TCShowScene.getAreas(scene)
    local lines = areas ~= nil and areas.lines or nil
    if lines == nil then
        return
    end
    local margin = TCShowScene.GRAVEL.margin
    layOutBed(scene, frameOf(scene), result, lines.dFrom - margin, lines.dTo + margin, lines.vFrom - margin,
        lines.vFrom + lines.count * lines.bayWidth + margin, { dFrom = true, dTo = true, vFrom = true, vTo = true },
        "linesGravel")
end

-- 188: the placed breeders' units in the scene's order (getAreas').
function TCShowScene.listBreederUnits(scene, areas)
    local list = {}
    for index = 1, #(scene.breeders or {}) do
        local unit = areas ~= nil and areas.breeders ~= nil and areas.breeders[index] or nil
        if unit ~= nil then
            table.insert(list, unit)
        end
    end
    return list
end

-- 182: the pens' bales (pure). One in a corner of each pen, which corner
-- from the scene's seed (TCAuctionScene.hash), along the pen's front or
-- back hurdle, its length along it, clear of the animal in the middle
-- (`bale` props with their pen's number). And at each end of each row, on
-- the straw past its end hurdle, two stacks side by side across it, end on
-- to the row, 2 or 3 high (`bale` props with `level` and `rowEnd`, 1 the
-- entrance end, 2 the far one). Added to result.props.
function TCShowScene.layOutPenBales(scene, result)
    local seed = scene.seed or 0
    local B = TCShowScene.PEN_BALE
    local half = TCShowScene.PENS.size * 0.5
    local offD = half - B.inset - B.width * 0.5
    local offV = half - B.inset - B.length * 0.5
    local frame = frameOf(scene)
    local cosA, sinA = math.cos(scene.angle), math.sin(scene.angle)
    for _, pen in ipairs(TCShowScene.getPens(scene)) do
        local pick = math.floor(TCAuctionScene.hash(seed, 80, pen.number) * 4) % 4
        local sideD = (pick % 2 == 0) and -1 or 1
        local sideV = (pick < 2) and -1 or 1
        -- The pen's middle in u, v; d runs along u by inSign.
        local dx, dz = pen.x - scene.cx, pen.z - scene.cz
        local u, v = dx * cosA + dz * sinA, -dx * sinA + dz * cosA
        local x, z = toWorld(scene, u + frame.inSign * sideD * offD, v + sideV * offV)
        local skew = (TCAuctionScene.hash(seed, 81, pen.number) - 0.5) * 2 * B.skew
        table.insert(result.props, { kind = "bale", x = x, z = z, yaw = yawOf(scene, 0, sideV) + skew,
            width = B.width, length = B.length, pen = pen.number })
    end

    -- 188: a bale in a corner of each breeder's pen, in the cell its
    -- animals leave (getBreederAnimalSpots).
    for index = 1, #(scene.breeders or {}) do
        local _, bale = TCShowScene.getBreederAnimalSpots(scene, index)
        if bale ~= nil then
            local skew = (TCAuctionScene.hash(seed, 87, index) - 0.5) * 2 * B.skew
            table.insert(result.props, { kind = "bale", x = bale.x, z = bale.z, yaw = bale.yaw + skew,
                width = B.width, length = B.length, breeder = index })
        end
    end

    local areas = TCShowScene.getAreas(scene)
    local pens = areas ~= nil and areas.pens or nil
    if pens == nil then
        return
    end
    local E = TCShowScene.PEN_END_STACKS
    local rowV = (pens.vFrom + pens.vTo) * 0.5
    local ends = { { d = pens.dFrom - E.out, sign = -1 }, { d = pens.dFrom + pens.count * pens.size + E.out, sign = 1 } }
    for endIndex, rowEnd in ipairs(ends) do
        for column = 1, 2 do
            local v = rowV + (column - 1.5) * E.apart
            local key = 100 + endIndex * 10 + column
            local levels = E.minLevels + math.floor(TCAuctionScene.hash(seed, 82, key) *
                (E.maxLevels - E.minLevels + 1)) % (E.maxLevels - E.minLevels + 1)
            local x, z = toWorld(scene, frame.uAt(rowEnd.d), v)
            for level = 0, levels - 1 do
                local skew = (TCAuctionScene.hash(seed, 83, key, level) - 0.5) * 2 * E.skew
                table.insert(result.props, { kind = "bale", x = x, z = z,
                    yaw = yawOf(scene, frame.inSign * rowEnd.sign, 0) + skew, width = B.width,
                    length = B.length, level = level, rowEnd = endIndex })
            end
        end
    end
end

-- 182: the ring's corner bales (pure). A stack in each of its four
-- corners, laid along one of the corner's hurdles, its shape and heights
-- from the scene's seed (RING_BALES, RING_BALE_SHAPES): `bale` props with
-- `level` and `ringCorner` (1-4). Added to result.props.
function TCShowScene.layOutRingBales(scene, areas, result)
    local ring = areas ~= nil and areas.ring or nil
    if ring == nil then
        return
    end
    local seed = scene.seed or 0
    local frame = frameOf(scene)
    local B, RB = TCShowScene.PEN_BALE, TCShowScene.RING_BALES
    local feet = TCShowScene.SIZES.hurdle.width * 0.5
    local shapes = TCShowScene.RING_BALE_SHAPES
    local corners = {
        { d = ring.dFrom, v = ring.vFrom, sd = 1, sv = 1 },
        { d = ring.dFrom, v = ring.vTo, sd = 1, sv = -1 },
        { d = ring.dTo, v = ring.vFrom, sd = -1, sv = 1 },
        { d = ring.dTo, v = ring.vTo, sd = -1, sv = -1 },
    }
    for index, corner in ipairs(corners) do
        local shape = shapes[math.floor(TCAuctionScene.hash(seed, 84, index) * #shapes) % #shapes + 1]
        local alongD = TCAuctionScene.hash(seed, 85, index) < 0.5
        -- The bales lie with their length along the hurdle they're against:
        -- `out` from it (to the bale's middle), from `start` along it.
        local out = feet + RB.inset + B.length * 0.5
        local start = feet + RB.inset + B.width * 0.5
        local function place(along, level, key)
            local d, v, yaw
            if alongD then
                d, v = corner.d + corner.sd * (start + along), corner.v + corner.sv * out
                yaw = yawOf(scene, 0, corner.sv)
            else
                d, v = corner.d + corner.sd * out, corner.v + corner.sv * (start + along)
                yaw = yawOf(scene, frame.inSign * corner.sd, 0)
            end
            local skew = (TCAuctionScene.hash(seed, 86, index * 10 + key, level) - 0.5) * 2 * RB.skew
            local x, z = toWorld(scene, frame.uAt(d), v)
            table.insert(result.props, { kind = "bale", x = x, z = z, yaw = yaw + skew, width = B.width,
                length = B.length, level = level, ringCorner = index })
        end
        local function levelsOf(key)
            return math.floor(TCAuctionScene.hash(seed, 84, index, key) * RB.maxLevels) % RB.maxLevels + 1
        end
        if shape == "column" then
            for level = 0, levelsOf(1) - 1 do
                place(0, level, 1)
            end
        elseif shape == "pair" then
            for column = 1, 2 do
                for level = 0, levelsOf(column) - 1 do
                    place((column - 1) * RB.apart, level, column)
                end
            end
        else
            place(0, 0, 1)
            place(RB.apart, 0, 2)
            place(RB.apart * 0.5, 1, 3)
        end
    end
end

-- 205: the ball-throwing stall inside its gazebo (pure): its stallholder
-- to one side (result.stalls), its buckets (props "throwBucket", each with
-- its points, `raise` above its ground and, for the one on the gazebo's
-- trestle table, baseOf: the stand's footprint, whose ground the gazebo
-- stands on), its chalkboard beside it, and result.throw = {
--   line = { x, z, nx, nz }: the throwing line (the front table's front
--     edge) and the way out of the stall to the lane, a unit vector,
--   targets = { { points, x, z, prop } } (prop: the bucket's),
--   balls = { { x, z } }: where each ball's put on the table,
--   tableProp: the front table's prop (its ground the balls' too),
--   x, z: the front table's middle,
-- }.
function TCShowScene.layOutThrowStall(scene, frame, stand, frontEdge, facing, standProp, tableProp, result)
    local T = TCShowScene.THROW_STALL
    local size = TCShowScene.SIZES.throwBucket
    local function at(along, inFromFront)
        return toWorld(scene, frame.uAt(stand.d + along), frontEdge + inFromFront)
    end
    local hx, hz = at(T.holderAlong, T.holderIn)
    table.insert(result.stalls, { role = TCShowScene.THROW_ROLE, x = hx, z = hz, yaw = facing })
    local lx, lz = at(0, T.lineIn)
    local ox, oz = at(0, T.lineIn - 1)
    local throw = { line = { x = lx, z = lz, nx = ox - lx, nz = oz - lz }, targets = {}, balls = {},
        tableProp = tableProp, x = tableProp.x, z = tableProp.z }
    for _, target in ipairs(T.targets) do
        local x, z = at(target.along, target["in"])
        local prop = { kind = "throwBucket", x = x, z = z, yaw = facing, width = size.width, length = size.length,
            points = target.points, raise = target.raise }
        if target.onStand then
            prop.baseOf = { x = standProp.x, z = standProp.z, yaw = standProp.yaw, width = standProp.width,
                length = standProp.length }
        end
        table.insert(result.props, prop)
        table.insert(throw.targets, { points = target.points, x = x, z = z, prop = prop })
    end
    for _, along in ipairs(T.balls.along) do
        local x, z = at(along, T.balls["in"])
        table.insert(throw.balls, { x = x, z = z })
    end
    local bx, bz = at(T.boardAlong, T.boardIn)
    local board = TCShowScene.SIZES.board
    table.insert(result.props, { kind = "board", x = bx, z = bz, yaw = facing, width = board.width,
        length = board.length, board = T.board })
    result.throw = throw
end

-- Lays the arena out (pure). Returns { props, spots, stalls,
-- mingles }, empty for a scene that isn't the show's. 171: stalls { role,
-- x, z, yaw (the stallholder, facing the lane) }, mingles { x, z, yaw }
-- (farmers' spots, kept off the crowd's). 195: candidates { x, z, yaw }
-- (the careers stand's candidates' places, by their showSpot). 205: throw
-- (the ball-throwing stall's, layOutThrowStall), or nil without one.
function TCShowScene.layOut(scene)
    local result = { props = {}, spots = {}, stalls = {}, mingles = {}, candidates = {} }
    if not TCShowScene.isShowDressing(scene) then
        return result
    end
    -- 169: the plots are on the ploughing ground, whatever the arena's room
    -- (189: and the match secretary's table by them).
    TCShowScene.layOutPlots(scene, result)
    TCShowScene.layOutPloughDesk(scene, result)
    TCShowScene.layOutSponsorBanners(scene, result)
    TCShowScene.layOutPloughWatchers(scene, result)
    local areas = TCShowScene.getAreas(scene)
    if areas == nil then
        return result
    end
    local frame = frameOf(scene)
    local seed = scene.seed or 0
    local groupCount = 1000

    local function add(kind, d, v, yaw, extra)
        local size = TCShowScene.SIZES[kind]
        local x, z = toWorld(scene, frame.uAt(d), v)
        local prop = { kind = kind, x = x, z = z, yaw = yaw, width = size.width, length = size.length }
        for key, value in pairs(extra or {}) do
            prop[key] = value
        end
        table.insert(result.props, prop)
        return prop
    end

    -- A run of hurdles from (d1, v1) to (d2, v2), a whole number of panels
    -- (the run's length over PANEL, rounded down). Each hurdle stands on
    -- its own feet, so there's no post at the joints. skip(i): leave panel
    -- i out (a gateway). kind: the hurdle's (182: the pens' are longer),
    -- `hurdle` by default.
    local function run(d1, v1, d2, v2, skip, kind)
        kind = kind or "hurdle"
        local panel = TCShowScene.SIZES[kind].length
        local dd, dv = d2 - d1, v2 - v1
        local length = math.sqrt(dd * dd + dv * dv)
        local count = math.floor(length / panel + 0.001)
        if count < 1 then
            return
        end
        local stepD, stepV = dd / length * panel, dv / length * panel
        local yaw = yawOf(scene, frame.inSign * dd, dv)
        for i = 1, count do
            local startD, startV = d1 + stepD * (i - 1), v1 + stepV * (i - 1)
            if skip == nil or not skip(i, count) then
                add(kind, startD + stepD * 0.5, startV + stepV * 0.5, yaw)
            end
        end
    end

    -- The ring, its near side with a gateway in the middle.
    local ring = areas.ring
    local gatePanels = TCShowScene.RING.gatePanels
    run(ring.dFrom, ring.vFrom, ring.dFrom, ring.vTo, function(i, count)
        local first = math.floor((count - gatePanels) / 2) + 1
        return i >= first and i < first + gatePanels
    end)
    run(ring.dFrom, ring.vTo, ring.dTo, ring.vTo)
    run(ring.dTo, ring.vTo, ring.dTo, ring.vFrom)
    run(ring.dTo, ring.vFrom, ring.dFrom, ring.vFrom)
    -- 182: bales stacked in the ring's corners.
    TCShowScene.layOutRingBales(scene, areas, result)

    -- 182: the results board, in front of the ring by its near corner (the
    -- ground between the near cross aisle and the ring is clear).
    local RB = TCShowScene.RESULTS_BOARD
    add("board", ring.dFrom - RB.out, ring.vTo - RB.inV, yawOf(scene, -frame.inSign, 0), { board = RB.board })

    -- The pens: back and front walls the row's length (a pen's front is
    -- one hurdle, its gate), and a divider across between each pen and at
    -- both ends.
    local pens = areas.pens
    if pens ~= nil then
        local size = pens.size
        local dTo = pens.dFrom + pens.count * size
        run(pens.dFrom, pens.vFrom, dTo, pens.vFrom, nil, "penHurdle")
        run(pens.dFrom, pens.vTo, dTo, pens.vTo, nil, "penHurdle")
        for i = 0, pens.count do
            local d = pens.dFrom + i * size
            run(d, pens.vFrom, d, pens.vTo, nil, "penHurdle")
        end
    end

    -- 188: each breeder's pen, hurdles all round, and a couple of the
    -- crowd at its front.
    local BR = TCShowScene.BREEDERS
    for _, unit in ipairs(TCShowScene.listBreederUnits(scene, areas)) do
        local pen = unit.pen
        run(pen.dFrom, pen.vFrom, pen.dTo, pen.vFrom, nil, "penHurdle")
        run(pen.dTo, pen.vFrom, pen.dTo, pen.vTo, nil, "penHurdle")
        run(pen.dTo, pen.vTo, pen.dFrom, pen.vTo, nil, "penHurdle")
        run(pen.dFrom, pen.vTo, pen.dFrom, pen.vFrom, nil, "penHurdle")
        local facing = unit.facing
        local lookYaw = yawOf(scene, -frame.inSign * facing.d, -facing.v)
        groupCount = groupCount + 1
        for p = 1, 2 do
            local share = p / 3 + (TCAuctionScene.hash(seed, 91, unit.index, p) - 0.5) * 0.1
            local d, v
            if unit.alongD then
                d = pen.dFrom + share * (pen.dTo - pen.dFrom)
                v = unit.front + facing.v * BR.visitorsOut
            else
                d = unit.front - BR.visitorsOut
                v = pen.vFrom + share * (pen.vTo - pen.vFrom)
            end
            local x, z = toWorld(scene, frame.uAt(d), v)
            table.insert(result.spots, { x = x, z = z, yaw = lookYaw, category = TCShowScene.SPOT.STAND,
                group = groupCount })
        end
    end

    -- 182: the straw under the pens, and a bale in each.
    TCShowScene.layOutStraw(scene, result)
    TCShowScene.layOutPenBales(scene, result)

    -- The stands, facing the lane, a couple of people at each. 171: a
    -- stall has a table at its front and a stallholder behind it.
    local stallIndices = {}
    for role, index in pairs(TCShowScene.getStallStands(#areas.stands)) do
        stallIndices[index] = role
    end
    local S = TCShowScene.STALL
    local C = TCShowScene.CANDIDATES
    for i, stand in ipairs(areas.stands) do
        local facing = yawOf(scene, 0, -1)
        local role = stallIndices[i]
        -- 182: a stall's gazebo carries its sign (TCAuctionProps.setStandSign).
        local standProp = add("stand", stand.d, stand.v, facing, { stall = role })
        local frontEdge = stand.v - TCShowScene.STANDS.depth * 0.5
        if role == TCShowScene.THROW_ROLE then
            -- 205: the ball-throwing stall.
            local tableProp = add("standTable", stand.d, frontEdge + S.tableIn, facing, { stall = role })
            TCShowScene.layOutThrowStall(scene, frame, stand, frontEdge, facing, standProp, tableProp, result)
        elseif role ~= nil then
            add("standTable", stand.d, frontEdge + S.tableIn, facing, { stall = role })
            local x, z = toWorld(scene, frame.uAt(stand.d), frontEdge + S.holderIn)
            table.insert(result.stalls, { role = role, x = x, z = z, yaw = facing })
        end
        if role == "careers" then
            -- 195: the candidates scattered round the careers gazebo.
            for p, place in ipairs(C.places) do
                local d = stand.d + place.along + (TCAuctionScene.hash(seed, 98, p, 1) - 0.5) * 2 * C.jitter
                local v = frontEdge + place["in"] + (TCAuctionScene.hash(seed, 98, p, 2) - 0.5) * 2 * C.jitter
                local yaw = yawOf(scene, frame.inSign * place.faceAlong, place.faceIn)
                    + (TCAuctionScene.hash(seed, 98, p, 3) - 0.5) * 2 * C.turn
                local x, z = toWorld(scene, frame.uAt(d), v)
                table.insert(result.candidates, { x = x, z = z, yaw = yaw })
            end
        end
        -- A couple of visitors in front of every stand.
        groupCount = groupCount + 1
        local front = frontEdge - 1.2
        local spread = role ~= nil and S.visitorSpread or 1.4
        for p = 1, 2 do
            local offset = (p - 1.5) * spread + (TCAuctionScene.hash(seed, 50, i, p) - 0.5) * 0.4
            local x, z = toWorld(scene, frame.uAt(stand.d + offset), front)
            table.insert(result.spots, { x = x, z = z, yaw = yawOf(scene, 0, 1),
                category = TCShowScene.SPOT.STAND, group = groupCount })
        end
    end

    -- The trailer lines: 182, one gravelled area, cones along both ends
    -- and the side facing the ring (its corners included), the back open.
    local lines = areas.lines
    if lines ~= nil then
        TCShowScene.layOutGravel(scene, result)
        local spacing = TCShowScene.GRAVEL.coneSpacing
        local vTo = lines.vFrom + lines.count * lines.bayWidth
        local across = math.max(1, math.floor((vTo - lines.vFrom) / spacing + 0.5))
        for k = 0, across do
            add("cone", lines.dFrom, lines.vFrom + k * (vTo - lines.vFrom) / across, 0)
        end
        local along = math.max(1, math.floor((lines.dTo - lines.dFrom) / spacing + 0.5))
        for k = 1, along do
            local d = lines.dFrom + k * (lines.dTo - lines.dFrom) / along
            add("cone", d, lines.vFrom, 0)
            add("cone", d, vTo, 0)
        end
        for _, sign in ipairs(TCShowScene.getDropOffSigns(scene, areas)) do
            local yaw = sign.faceV ~= nil and yawOf(scene, 0, sign.faceV) or yawOf(scene, -frame.inSign, 0)
            add("showDropOffSign", sign.d, sign.v, yaw)
        end
        -- 190: the livestock steward's table by an end of the lines.
        TCShowScene.layOutLivestockDesk(scene, areas, result)
    end

    -- Ringside: people along the ring's long sides, facing in.
    local R = TCShowScene.RINGSIDE
    for sideIndex, side in ipairs({ { v = ring.vFrom - R.standoff, face = 1 }, { v = ring.vTo + R.standoff, face = -1 } }) do
        local count = math.floor((ring.dTo - ring.dFrom) / R.spacing)
        for k = 1, count do
            local x, z = toWorld(scene, frame.uAt(ring.dFrom + (k - 0.5) * R.spacing), side.v)
            if TCAuctionScene.hash(seed, 60 + sideIndex, k) < R.share then
                groupCount = groupCount + 1
                table.insert(result.spots, { x = x, z = z, yaw = yawOf(scene, 0, side.face),
                    category = TCShowScene.SPOT.RING, group = groupCount })
            else
                -- 171: a place the spectators left, for a farmer.
                table.insert(result.mingles, { x = x, z = z, yaw = yawOf(scene, 0, side.face) })
            end
        end
    end
    return result
end
