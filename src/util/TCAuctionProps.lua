-- Auction site dressing (140): the engine half. Loads the props
-- TCAuctionScene lays out from the site's synced scene (AuctionSite:
-- getScene) and takes them away when the site goes: the car park, the food
-- van, picnic benches, bins, toilets, the sale office, bunting, straw
-- bales, the site signs and the chalkboards. Plus the crowd's murmur (a
-- local sound) while people are about.
--
-- Plain models, never placeables or vehicles (nothing saved, sold or in
-- the construction menu), loaded with vanilla's shared i3d loads, one at
-- a time asynchronously so a site going up doesn't stall a frame. Built on
-- every machine with a client, and on the server (a dedicated one too) for
-- the props with collision (MODELS' collision), as 136's signs: the server
-- runs vehicles' physics, so without them there nothing would stop a
-- vehicle driving through a car. Bunting and bales have none.
--
-- The vanilla models (traffic cars, a park bin, a square bale) are the base game's own, read from $data; ours come from
-- dev/tools (dev/docs/auction-site-props.md). Anything here is the user's to
-- swap.

TCAuctionProps = {}

-- Ours, relative to the mod; vanilla's from $data. originX/originZ: where the
-- footprint's middle is in the model's own frame (the model is set so that
-- point lands on the prop's spot). yawOffset turns the model against the
-- way the prop faces. collision: loaded on a server too, and added to
-- physics.
TCAuctionProps.MODELS = {
    -- Side on to its footprint, its hatch to the front: set 1.6 m forward
    -- of the footprint's middle, so its counter meets the queue.
    foodVan = { filename = "i3d/auctionFoodVan.i3d", isMod = true, originZ = -1.6, collision = true },
    bench = { filename = "i3d/auctionPicnicBench.i3d", isMod = true, collision = true },
    bin = { filename = "$data/maps/mapEU/textures/props/parkTrashCan.i3d", collision = true },
    toilet = { filename = "i3d/auctionToilet.i3d", isMod = true, collision = true },
    office = { filename = "i3d/auctionGazebo.i3d", isMod = true, collision = true },
    bunting = { filename = "i3d/auctionBunting.i3d", isMod = true },
    -- Its length (1.2 m) runs along its own z: turned so it's across, as
    -- the layout has it. Its root is its middle.
    bale = { filename = "$data/objects/bales/squarebales/squarebale120/squarebale120.i3d", yawOffset = math.pi / 2,
        heightOffset = 0.175, stackHeight = 0.35 },
    sign = { filename = "i3d/auctionSiteSign.i3d", isMod = true, collision = true },
    gateSign = { filename = "i3d/auctionGateSign.i3d", isMod = true, collision = true },
    board = { filename = "i3d/auctionBoard.i3d", isMod = true, collision = true },
    -- 165: the show's arena (TCShowScene). childName: only that node of the
    -- file is used (found by name anywhere below its root), the rest
    -- thrown away: a cone's look without its loose body. The user's to
    -- swap:
    --   hurdle: ours (182, genShowPropsI3d.py), a galvanised hurdle 3 m
    --     along its own z (TCShowScene.PANEL), its origin at its middle,
    --     standing on its own feet: neighbours meet upright to upright;
    --   cone: the US traffic cone's look (no collision: it'd be knocked
    --     about as a loose body);
    --   stand: our own sale office gazebo, as a trade stand (182: with a
    --     fascia board on a stall's, genShowPropsI3d.py: setUp shows its
    --     stall's face, STAND_SIGN_FACES, or hides it).
    hurdle = { filename = "i3d/showHurdle.i3d", isMod = true, collision = true },
    -- 182: the pens' hurdle, the same 4 m long (room for a cow).
    penHurdle = { filename = "i3d/showPenHurdle.i3d", isMod = true, collision = true },
    cone = { filename = "$data/maps/mapUS/textures/props/trafficCone.i3d", childName = "visual_lod" },
    stand = { filename = "i3d/showStand.i3d", isMod = true, collision = true },
    showGateSign = { filename = "i3d/showGateSign.i3d", isMod = true, collision = true },
    -- 182: the drop-off zone's board by the trailer lines, the site sign's
    -- with its own face (genAuctionSiteSignI3d.py).
    showDropOffSign = { filename = "i3d/showDropOffSign.i3d", isMod = true, collision = true },
    -- 169: the ploughing plots' pegs (TCShowScene.layOutPlots). Ours (182,
    -- genShowPropsI3d.py), the user's to swap: an oak stake with a white
    -- flag at each corner, and the start peg, an oak post with a white
    -- number board (its plot's number shown, setUp). Neither has collision:
    -- a tractor on the headland mustn't catch one (187: nor an AI driving
    -- the plot get stuck on one).
    plotPeg = { filename = "i3d/showPlotPeg.i3d", isMod = true },
    plotStartPeg = { filename = "i3d/showPlotStartPeg.i3d", isMod = true },
    -- 171: a stall's table at its gazebo's front (TCShowScene's stalls).
    -- The base game's wooden table (mapEU), the user's to swap.
    standTable = { filename = "$data/maps/mapEU/textures/props/woodenTable.i3d", collision = true },
    -- 182: a rosette on a pen's front hurdle (TCShowScene.layOutPens),
    -- ours (genShowPropsI3d.py), the user's to swap: one model, its colour
    -- a child shown (ROSETTE_FACES). No collision.
    rosette = { filename = "i3d/showRosette.i3d", isMod = true },
    -- 182: an animal in its pen (TCShowScene.layOutPens): no file of its
    -- own. The animal system's animated model for its subtype and age,
    -- playing an idle clip (TCShowAnimalAnimation), or its posed model as
    -- vanilla's LivestockTrailer shows one when that can't be found
    -- (resolve), the whole file kept, its coat set in setUp. No collision.
    animal = { wholeFile = true },
    -- 182: a tile of the pens' straw bed (TCShowScene.layOutStraw), ours
    -- (genShowPropsI3d.py), a straw plane as vanilla's barns have, the
    -- user's to swap: a child a set of faded sides, one shown (setUp, by
    -- prop.fade), scaled to fit (prop.scaleX, scaleZ). Flat, so it follows
    -- the ground's slope (followGround) rather than sitting at its lowest
    -- corner. No collision.
    penStraw = { filename = "i3d/showPenStraw.i3d", isMod = true, followGround = true },
    -- 182: a tile of the trailer lines' gravel (TCShowScene.layOutGravel),
    -- ours (genShowPropsI3d.py), the straw's way in a terrain gravel, the
    -- user's to swap: a child a set of faded sides, scaled to fit, following
    -- the ground. No collision.
    linesGravel = { filename = "i3d/showGravel.i3d", isMod = true, followGround = true },
    -- 192: the ploughing match sponsor's banner (TCShowScene.
    -- layOutSponsorBanners), ours (genShowPropsI3d.py), the user's to swap:
    -- a galvanised pole with a tall white banner beside it, its bottom 8 ft
    -- up, the sponsor's logo on both faces (setUp: setBannerLogo). Its
    -- origin at the pole's foot, the banner along its +x, facing +z.
    sponsorBanner = { filename = "i3d/showSponsorBanner.i3d", isMod = true, originX = 0.65, collision = true },
}
-- The rosette's colours (genShowPropsI3d.py): colours (0) > one per entry,
-- in this order.
TCAuctionProps.ROSETTE_FACES = { "first", "second", "third", "commended", "champion" }
-- 182: the stands' fascia faces (genShowPropsI3d.py's showStand): sign (3)
-- > faces (1) > one per entry, in this order, by the stall's role
-- (TCShowScene.STALL_ROLES).
TCAuctionProps.STAND_SIGN_FACES = { "association", "careers" }
-- The bale's straw (vanilla's straw bale texture, as Bale's STRAW fill type).
TCAuctionProps.BALE_STRAW = "$data/objects/bales/squarebales/squarebale120/fillTypes/straw_diffuse.dds"

-- The site sign's faces (genAuctionSiteSignI3d.py): visuals (0) > faces (2)
-- > one per FACES entry, in this order; visuals > digits (3) > six slots
-- (0-5) of the digits 0-9, and the dash (6).
TCAuctionProps.SIGN_FACES = { "hours", "food", "parking", "toilets", "lots" }

-- The crowd's murmur: vanilla's farmers' market (mapUS), a loop at each of
-- the scene's sound spots, as loud as the share of the crowd that's there.
TCAuctionProps.SOUND = {
    filename = "$data/sounds/placeables/productions/farmersMarketIndoor.ogg",
    radius = 80,
    innerRadius = 20,
    volume = 1.5,
    height = 1.6,
}

-- Live state (this machine only): the scene's seed the props are for, and
-- each prop { prop, node, requestId }.
TCAuctionProps.active = nil
-- Cars' XMLs, read once a session: { filename, colours = { { r, g, b } },
-- colourNodes = { "2|0", ... } } or false.
TCAuctionProps.carData = {}

-- Engine helpers -------------------------------------------------------------------------

local function getFilename(model)
    if model.isMod then
        return Utils.getFilename(model.filename, TheContractor.dir)
    end
    return Utils.getFilename(model.filename, nil)
end

-- A node by an index path below it ("2|0": child 2, then its child 0).
local function nodeAt(root, path)
    local node = root
    for index in string.gmatch(path, "%d+") do
        local i = tonumber(index)
        if node == nil or i >= getNumOfChildren(node) then
            return nil
        end
        node = getChildAt(node, i)
    end
    return node
end

-- Every node below root, depth first.
local function eachNode(root, func)
    func(root)
    for i = getNumOfChildren(root) - 1, 0, -1 do
        eachNode(getChildAt(root, i), func)
    end
end

-- A car's XML (legacy XML API), once a session.
function TCAuctionProps.getCarData(model)
    local cached = TCAuctionProps.carData[model.xml]
    if cached ~= nil then
        return cached or nil
    end
    local filename = Utils.getFilename(model.xml, nil)
    local xmlFile = fileExists(filename) and loadXMLFile("tcAuctionCar", filename) or nil
    if xmlFile == nil or xmlFile == 0 then
        TCLog.warning("TheContractor: auction car '%s' not found", filename)
        TCAuctionProps.carData[model.xml] = false
        return nil
    end
    local data = {
        filename = getXMLString(xmlFile, "vehicle.assets#filenameParked") or getXMLString(xmlFile, "vehicle.assets#filename"),
        colours = {},
        colourNodes = {},
    }
    local i = 0
    while true do
        local rgb = getXMLString(xmlFile, string.format("vehicle.assets.colors.availableColors.color(%d)#rgb", i))
        if rgb == nil then
            break
        end
        local r, g, b = string.match(rgb, "([%d%.]+)%s+([%d%.]+)%s+([%d%.]+)")
        if r ~= nil then
            table.insert(data.colours, { tonumber(r), tonumber(g), tonumber(b) })
        end
        i = i + 1
    end
    i = 0
    while true do
        local path = getXMLString(xmlFile, string.format("vehicle.assets.colors.colorNodes.colorNode(%d)#node", i))
        if path == nil then
            break
        end
        table.insert(data.colourNodes, path)
        i = i + 1
    end
    delete(xmlFile)
    if data.filename == nil then
        TCAuctionProps.carData[model.xml] = false
        return nil
    end
    TCAuctionProps.carData[model.xml] = data
    return data
end

-- Paints a car's body: on each paint node, the material slots that are
-- the body paint (vanilla names it "<car>_metalPainted_mat"; the trim's
-- "...PaintedBlack" and the like are left). Returns how many were painted.
local function paintCar(component, data, colour)
    local painted = 0
    for _, path in ipairs(data.colourNodes) do
        local node = nodeAt(component, path)
        if node ~= nil and getHasClassId(node, ClassIds.SHAPE) then
            for m = 0, getNumOfMaterials(node) - 1 do
                local slot = getMaterialSlotName(node, m)
                if slot ~= nil and string.find(string.lower(slot), "_metalpainted_mat$") ~= nil and
                        getHasShaderParameter(node, "colorScale", m) then
                    setShaderParameter(node, "colorScale", colour[1], colour[2], colour[3], 0, false, m)
                    painted = painted + 1
                end
            end
        end
    end
    return painted
end

-- Readies a loaded model for its prop (its node is the i3d's first child).
local function setUp(node, prop, data)
    local kind = prop.kind
    if kind == "car" then
        -- Parked and empty: no driver, and its real lights (the light
        -- sources) off. The lamps' own meshes (staticLights, beside them in
        -- lights) stay: they're what's behind the clear lenses, and without
        -- them you see through the car. They only glow when lit.
        for i = getNumOfChildren(node) - 1, 0, -1 do
            local child = getChildAt(node, i)
            local name = getName(child)
            if name == "driver" then
                setVisibility(child, false)
            end
        end
        -- The lamps' meshes are lit by their shader's lightIds0, as vanilla's
        -- traffic switches them (TrafficSystem); the models come with it on,
        -- so the indicators blink as if the alarm's going. All off.
        eachNode(node, function(child)
            if getName(child) == "realLights" then
                setVisibility(child, false)
            elseif getHasClassId(child, ClassIds.SHAPE) and getHasShaderParameter(child, "lightIds0") then
                setShaderParameter(child, "lightIds0", 0, 0, 0, 0, false)
            end
        end)
        if data ~= nil and #data.colours > 0 then
            local colour = data.colours[math.floor((prop.colour or 0) * #data.colours) % #data.colours + 1]
            local painted = paintCar(node, data, colour)
            if painted == 0 and not TCAuctionProps.reportedPaint then
                TCAuctionProps.reportedPaint = true
                TCLog.info("TheContractor: auction car %s: no paint slot found to colour", getName(node))
            end
        end
    elseif kind == "board" then
        -- visuals (0) > one board per BOARDS entry: the prop's shown.
        local visuals = getChildAt(node, 0)
        for i = 0, getNumOfChildren(visuals) - 1 do
            setVisibility(getChildAt(visuals, i), i == (prop.board or 1) - 1)
        end
    elseif kind == "sign" then
        TCAuctionProps.setSignFace(node, prop)
    elseif kind == "stand" then
        TCAuctionProps.setStandSign(node, prop)
    elseif kind == "plotStartPeg" then
        -- visuals (0) > numbers (2) > one per plot number: its plot's shown.
        local visuals = getChildAt(node, 0)
        local numbers = getNumOfChildren(visuals) > 2 and getChildAt(visuals, 2) or nil
        if numbers ~= nil then
            for i = 0, getNumOfChildren(numbers) - 1 do
                setVisibility(getChildAt(numbers, i), i == (prop.plot or 1) - 1)
            end
        end
    elseif kind == "animal" then
        -- data: { visualAnimal, asset } (resolve). Its coat, as
        -- LivestockTrailer:onAnimalLoaded sets it, from the pen's variation.
        local variations = data ~= nil and data.visualAnimal.variations or nil
        local variation = variations ~= nil and variations[TCShowPens.getVariationIndex(prop.variation, #variations)] or nil
        if variation ~= nil and I3DUtil ~= nil and I3DUtil.setShaderParameterRec ~= nil then
            I3DUtil.setShaderParameterRec(node, "atlasInvSizeAndOffsetUV", 1 / variation.numTilesU,
                1 / variation.numTilesV, variation.tileUIndex / variation.numTilesU,
                variation.tileVIndex / variation.numTilesV)
            -- Posed, as the trailer does; the animated mesh's dirt keeps
            -- its tiling (TCShowAnimalAnimation.start).
            if data.asset == nil then
                I3DUtil.setShaderParameterRec(node, "dirt", 0, nil, nil, nil)
            end
        end
    elseif kind == "penStraw" or kind == "linesGravel" then
        -- One child a set of faded sides (TCShowScene.STRAW_FADE's sum).
        for i = 0, getNumOfChildren(node) - 1 do
            setVisibility(getChildAt(node, i), i == (prop.fade or 0))
        end
    elseif kind == "sponsorBanner" then
        TCAuctionProps.setBannerLogo(node, prop)
    elseif kind == "rosette" then
        local colours = getNumOfChildren(node) > 0 and getChildAt(node, 0) or nil
        if colours ~= nil then
            for i, colour in ipairs(TCAuctionProps.ROSETTE_FACES) do
                if i <= getNumOfChildren(colours) then
                    setVisibility(getChildAt(colours, i - 1), colour == prop.rosette)
                end
            end
        end
    end
end

-- 192: a brand's logo as a file a material can take (BrandManager's
-- image, the .dds beside a .png name, as the GUI loads it), or nil for no
-- brand or no image.
function TCAuctionProps.getBrandLogoFilename(brandName)
    local brand = brandName ~= nil and g_brandManager ~= nil and g_brandManager:getBrandByName(brandName) or nil
    local filename = brand ~= nil and brand.image or nil
    if filename == nil or filename == "" then
        return nil
    end
    if string.lower(string.sub(filename, -4)) == ".png" then
        local dds = string.sub(filename, 1, -5) .. ".dds"
        if fileExists(dds) then
            return dds
        end
    end
    return filename
end

-- 192: one of a sponsor's banner colours { r, g, b } (part: banner or
-- logo, TCPloughMatch.SPONSOR_COLOURS; a template is the game's brand
-- paint), or nil for none.
function TCAuctionProps.getBrandColour(brandName, part)
    local colours = brandName ~= nil and TCPloughMatch.SPONSOR_COLOURS[brandName] or nil
    local colour = colours ~= nil and colours[part] or nil
    if type(colour) == "table" then
        return colour
    end
    if colour == nil or g_vehicleMaterialManager == nil or
            g_vehicleMaterialManager.getMaterialTemplateColorByName == nil then
        return nil
    end
    return g_vehicleMaterialManager:getMaterialTemplateColorByName(colour)
end

-- Dyes a colorShader shape one colour (its colour mixed in fully).
local function dye(shape, colour)
    if colour ~= nil and getHasShaderParameter(shape, "color") then
        setShaderParameter(shape, "color", colour[1], colour[2], colour[3], 0, false)
        setShaderParameter(shape, "mixAmount", 1, 0, 0, 0, false)
    end
end

-- 192: the sponsor's banner (visuals (0) > pole, cloth, logoFront,
-- logoBack, genShowPropsI3d.py's): the cloth dyed the brand's colour
-- (colorShader's color, mixed in fully; left white without one), the
-- brand's logo on each face (tinted one colour for a brand with a logo
-- colour), or the faces hidden (the banner left plain) without it. A server with no client leaves them.
function TCAuctionProps.setBannerLogo(node, prop)
    if g_dedicatedServer ~= nil or not g_currentMission:getIsClient() then
        return
    end
    local visuals = getNumOfChildren(node) > 0 and getChildAt(node, 0) or nil
    if visuals == nil then
        return
    end
    local filename = TCAuctionProps.getBrandLogoFilename(prop.brand)
    if filename == nil and not TCAuctionProps.reportedBrand then
        TCAuctionProps.reportedBrand = true
        TCLog.info("TheContractor: sponsor banner: no logo for brand %s", tostring(prop.brand))
    end
    for i = 0, getNumOfChildren(visuals) - 1 do
        local face = getChildAt(visuals, i)
        local name = getName(face)
        if name == "cloth" then
            dye(face, TCAuctionProps.getBrandColour(prop.brand, "banner"))
        elseif name == "logoFront" or name == "logoBack" then
            if filename ~= nil then
                local material = setMaterialDiffuseMapFromFile(getMaterial(face, 0), filename, true, true, false)
                if material ~= nil then
                    setMaterial(face, material, 0)
                end
                dye(face, TCAuctionProps.getBrandColour(prop.brand, "logo"))
            end
            setVisibility(face, filename ~= nil)
        end
    end
end

-- 182: a stand's fascia: shown with its stall's face, or hidden on a stand
-- that isn't a stall (or a model swapped for one without the sign).
function TCAuctionProps.setStandSign(node, prop)
    local sign = getNumOfChildren(node) > 3 and getChildAt(node, 3) or nil
    if sign == nil or getName(sign) ~= "sign" then
        return
    end
    local faces = getNumOfChildren(sign) > 1 and getChildAt(sign, 1) or nil
    local shown = false
    if faces ~= nil then
        for i, role in ipairs(TCAuctionProps.STAND_SIGN_FACES) do
            if i - 1 < getNumOfChildren(faces) then
                setVisibility(getChildAt(faces, i - 1), role == prop.stall)
                shown = shown or role == prop.stall
            end
        end
    end
    setVisibility(sign, shown)
end

-- The site sign's face, and for a row's sign its lots' numbers.
function TCAuctionProps.setSignFace(node, prop)
    local visuals = getChildAt(node, 0)
    local faces = getChildAt(visuals, 2)
    for i, face in ipairs(TCAuctionProps.SIGN_FACES) do
        if i - 1 < getNumOfChildren(faces) then
            setVisibility(getChildAt(faces, i - 1), face == prop.face)
        end
    end
    local digits = getChildAt(visuals, 3)
    local text = prop.face == "lots" and TCAuctionProps.getLotsText(prop.lotFrom, prop.lotTo) or ""
    local layout = TCAuctionProps.layOutGlyphs(text, TCAuctionProps.GLYPH_WIDTH, TCAuctionProps.DASH_WIDTH)
    -- Six digit slots (each ten shapes, 0-9) and a dash.
    local slot = 0
    local dash = getChildAt(digits, 6)
    setVisibility(dash, false)
    for _, glyph in ipairs(layout) do
        if glyph.char == "-" then
            setVisibility(dash, true)
            setTranslation(dash, glyph.x, 0, 0)
        elseif slot < 6 then
            local slotNode = getChildAt(digits, slot)
            setVisibility(slotNode, true)
            setTranslation(slotNode, glyph.x, 0, 0)
            local digit = tonumber(glyph.char)
            for d = 0, 9 do
                setVisibility(getChildAt(slotNode, d), d == digit)
            end
            slot = slot + 1
        end
    end
    for s = slot, 5 do
        setVisibility(getChildAt(digits, s), false)
    end
end

-- The glyphs' widths on the sign (metres; genAuctionSiteSignI3d.py's
-- DIGIT_WIDTH and DASH_WIDTH, the digits all one width).
TCAuctionProps.GLYPH_WIDTH = 0.1
TCAuctionProps.DASH_WIDTH = 0.1

-- "12-24", or "7" for a row of one lot (pure).
function TCAuctionProps.getLotsText(lotFrom, lotTo)
    if lotFrom == nil then
        return ""
    end
    if lotTo == nil or lotTo == lotFrom then
        return tostring(lotFrom)
    end
    return string.format("%d-%d", lotFrom, lotTo)
end

-- Each glyph's middle across the sign, the line centred on 0 (pure).
-- Returns { { char, x } }.
function TCAuctionProps.layOutGlyphs(text, glyphWidth, dashWidth)
    local widths, total = {}, 0
    for i = 1, #text do
        local char = string.sub(text, i, i)
        widths[i] = char == "-" and dashWidth or glyphWidth
        total = total + widths[i]
    end
    local glyphs = {}
    local x = -total * 0.5
    for i = 1, #text do
        table.insert(glyphs, { char = string.sub(text, i, i), x = x + widths[i] * 0.5 })
        x = x + widths[i]
    end
    return glyphs
end

-- The ground under a prop: the lowest under its footprint's corners and
-- middle, so nothing floats on a slope.
local function getBaseHeight(prop)
    local lowest = getTerrainHeightAtWorldPos(g_terrainNode, prop.x, 0, prop.z)
    for _, corner in ipairs(TCAuctionLayout.getFootprintCorners(prop.x, prop.z, prop.yaw, prop.width, prop.length)) do
        lowest = math.min(lowest, getTerrainHeightAtWorldPos(g_terrainNode, corner.x, 0, corner.z))
    end
    return lowest
end

-- Puts a loaded model on its prop's spot.
local function place(node, prop, model)
    local yaw = prop.yaw + (model.yawOffset or 0)
    local fx, fz = math.sin(yaw), math.cos(yaw)
    local rx, rz = fz, -fx
    -- A prop's own offsetX moves the model along its x, its footprint
    -- staying put (182's rosettes, on their hurdle's footprint).
    local ox, oz = (model.originX or 0) - (prop.offsetX or 0), model.originZ or 0
    local x = prop.x - rx * ox - fx * oz
    local z = prop.z - rz * ox - fz * oz
    if prop.kind == "car" then
        -- Its root is the rear axle: back from the middle by its forward.
        local car = TCAuctionScene.CAR_MODELS[prop.model]
        local forward = car ~= nil and car.forward or 0
        x, z = prop.x - fx * forward, prop.z - fz * forward
        -- Sat on the slope: its nose and tail on the ground.
        local half = car ~= nil and car.length * 0.5 or 2
        local frontY = getTerrainHeightAtWorldPos(g_terrainNode, prop.x + fx * half, 0, prop.z + fz * half)
        local backY = getTerrainHeightAtWorldPos(g_terrainNode, prop.x - fx * half, 0, prop.z - fz * half)
        local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
        setTranslation(node, x, y, z)
        local dy = (frontY - backY) / (half * 2)
        setDirection(node, fx, dy, fz, 0, 1, 0)
        return
    end
    -- 182: a flat prop (the pens' straw) tilted to the plane through the
    -- ground at its footprint's sides' middles, its middle on the ground.
    if model.followGround then
        local halfL, halfW = (prop.length or 0) * 0.5, (prop.width or 0) * 0.5
        local function groundAt(along, across)
            return getTerrainHeightAtWorldPos(g_terrainNode, x + fx * along + rx * across, 0,
                z + fz * along + rz * across)
        end
        local slopeF = halfL > 0 and (groundAt(halfL, 0) - groundAt(-halfL, 0)) / (2 * halfL) or 0
        local slopeR = halfW > 0 and (groundAt(0, halfW) - groundAt(0, -halfW)) / (2 * halfW) or 0
        -- up = forward x right, forward (fx, slopeF, fz), right (rx, slopeR, rz).
        local ux = slopeF * rz - fz * slopeR
        local uy = fz * rx - fx * rz
        local uz = fx * slopeR - slopeF * rx
        setTranslation(node, x, getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) + (model.heightOffset or 0), z)
        setDirection(node, fx, slopeF, fz, ux, uy, uz)
        setScale(node, prop.scaleX or 1, 1, prop.scaleZ or 1)
        return
    end
    -- A stacked prop (the bales) sits its level's height up.
    local stacked = (prop.level or 0) * (model.stackHeight or 0)
    setTranslation(node, x, getBaseHeight(prop) + (model.heightOffset or 0) + stacked, z)
    setRotation(node, 0, yaw, 0)
end

-- Loading -----------------------------------------------------------------------------------

-- Whether this machine loads a prop: with a client, everything; a server
-- without one, only what has collision.
local function isWanted(prop)
    if g_dedicatedServer == nil and g_currentMission:getIsClient() then
        return true
    end
    if prop.kind == "car" then
        return true
    end
    local model = TCAuctionProps.MODELS[prop.kind]
    return model ~= nil and model.collision == true
end

-- 182: the visual animal for an animal prop's subtype and age (the animal
-- system's: { filenamePosed, variations }), or nil.
function TCAuctionProps.getVisualAnimal(prop)
    local animalSystem = g_currentMission.animalSystem
    local subTypeIndex = animalSystem ~= nil and prop.subTypeName ~= nil and
        animalSystem:getSubTypeIndexByName(prop.subTypeName) or nil
    local visual = subTypeIndex ~= nil and animalSystem:getVisualByAge(subTypeIndex, prop.age or 0) or nil
    local visualAnimal = visual ~= nil and visual.visualAnimal or nil
    if visualAnimal == nil or visualAnimal.filenamePosed == nil then
        return nil
    end
    return visualAnimal
end

-- The prop's file and model entry, or nil.
local function resolve(prop)
    if prop.kind == "animal" then
        local visualAnimal = TCAuctionProps.getVisualAnimal(prop)
        if visualAnimal == nil then
            return nil
        end
        local asset = TCShowAnimalAnimation.getAsset(prop.subTypeName, visualAnimal)
        local filename = asset ~= nil and asset.filename or visualAnimal.filenamePosed
        return filename, TCAuctionProps.MODELS.animal, { visualAnimal = visualAnimal, asset = asset }
    end
    if prop.kind == "car" then
        local car = TCAuctionScene.CAR_MODELS[prop.model]
        local data = car ~= nil and TCAuctionProps.getCarData(car) or nil
        if data == nil then
            return nil
        end
        return Utils.getFilename(data.filename, nil), { collision = true }, data
    end
    local model = TCAuctionProps.MODELS[prop.kind]
    if model == nil then
        return nil
    end
    return getFilename(model), model, nil
end

function TCAuctionProps.onModelLoaded(_, root, failedReason, args)
    local active, entry = TCAuctionProps.active, args.entry
    -- 182: a late prop dropped while it loaded (dropLateProps) is stale too.
    local stale = active == nil or active.generation ~= args.generation or entry.dropped
    if root == nil or root == 0 then
        if not stale then
            active.loading = nil
            local data = args.data
            if entry.prop.kind == "animal" and data ~= nil and data.asset ~= nil then
                -- 182: an animated animal that won't load stands posed
                -- instead: this one queued again, the rest from now on.
                TCShowAnimalAnimation.markFailed(data.visualAnimal, data.asset)
                table.insert(active.entries, { prop = entry.prop, late = entry.late })
                for i = #active.entries, 1, -1 do
                    if active.entries[i] == entry then
                        table.remove(active.entries, i)
                        if i < active.next then
                            active.next = active.next - 1
                        end
                        break
                    end
                end
                return
            end
            TCLog.warning("TheContractor: auction prop '%s' could not be loaded", tostring(args.filename))
        end
        return
    end
    if stale then
        delete(root)
        if entry.requestId ~= nil then
            g_i3DManager:releaseSharedI3DFile(entry.requestId)
        end
        return
    end
    active.loading = nil
    local prop, model = entry.prop, args.model
    local node = nil
    if model.childName ~= nil then
        node = TCAuctionProps.findNode(root, model.childName)
        if node == nil then
            TCLog.warning("TheContractor: auction prop '%s' has no node '%s'", tostring(args.filename),
                model.childName)
            delete(root)
            return
        end
    elseif model.wholeFile then
        node = root
    else
        node = getChildAt(root, 0)
    end
    link(getRootNode(), node)
    if node ~= root then
        delete(root)
    end
    if prop.kind == "bale" then
        node = TCAuctionProps.takeBaleVisual(node)
    end
    if node ~= nil then
        setUp(node, prop, args.data)
        place(node, prop, model)
        if model.collision then
            addToPhysics(node)
        end
        entry.node = node
        -- 182: an animated animal brought to life.
        if prop.kind == "animal" and args.data ~= nil and args.data.asset ~= nil then
            TCShowAnimalAnimation.start(node, args.data.asset, entry)
        end
    end
end

-- 165: the first node named name below root (depth first), or nil.
function TCAuctionProps.findNode(root, name)
    local found = nil
    eachNode(root, function(node)
        if found == nil and node ~= root and getName(node) == name then
            found = node
        end
    end)
    return found
end

-- A bale's look without its body: the visual, out from under the dynamic
-- rigid body (deleted), in straw. Returns the visual's new holder.
function TCAuctionProps.takeBaleVisual(body)
    local visual = nil
    for i = 0, getNumOfChildren(body) - 1 do
        local child = getChildAt(body, i)
        if string.find(getName(child), "_vis", 1, true) ~= nil then
            visual = child
        end
    end
    if visual == nil then
        delete(body)
        return nil
    end
    local holder = createTransformGroup("tcAuctionBale")
    link(getRootNode(), holder)
    link(holder, visual)
    setTranslation(visual, 0, 0, 0)
    setRotation(visual, 0, 0, 0)
    delete(body)
    local material = getMaterial(visual, 0)
    if material ~= nil and material ~= 0 then
        local straw = Utils.getFilename(TCAuctionProps.BALE_STRAW, nil)
        local strawMaterial = setMaterialDiffuseMapFromFile(material, straw, true, true, false)
        if strawMaterial ~= nil and strawMaterial ~= 0 then
            setMaterial(visual, strawMaterial, 0)
        end
    end
    return holder
end

-- Starts the next prop's load, one at a time.
local function loadNext(active)
    while active.loading == nil and active.next <= #active.entries do
        local entry = active.entries[active.next]
        active.next = active.next + 1
        local filename, model, data = resolve(entry.prop)
        if filename ~= nil then
            active.loading = entry
            local args = { entry = entry, model = model, data = data, generation = active.generation,
                filename = filename }
            entry.requestId = g_i3DManager:loadSharedI3DFileAsync(filename, false, false, TCAuctionProps.onModelLoaded,
                nil, args)
            return
        end
    end
end

-- The props for a scene, replacing any. scene: nil to take them away.
function TCAuctionProps.build(scene)
    TCAuctionProps.clear()
    if scene == nil then
        return
    end
    local dressed = TCAuctionScene.layOut(scene)
    TCAuctionProps.generation = (TCAuctionProps.generation or 0) + 1
    local active = {
        seed = scene.seed,
        generation = TCAuctionProps.generation,
        entries = {},
        next = 1,
        sounds = {},
        dressed = dressed,
    }
    for _, prop in ipairs(dressed.props) do
        if isWanted(prop) then
            table.insert(active.entries, { prop = prop })
        end
    end
    TCAuctionProps.active = active
    TCAuctionProps.addSounds(active, dressed.sounds)
    TCLog.info("TheContractor: auction site dressing: %d props (%d cars) to load", #active.entries,
        dressed.carCount or 0)
    loadNext(active)
end

-- Takes every prop and sound away. A load still on its way deletes itself
-- when it lands (its generation's gone).
function TCAuctionProps.clear()
    local active = TCAuctionProps.active
    if active == nil then
        return
    end
    for _, entry in ipairs(active.entries) do
        TCShowAnimalAnimation.release(entry)
        if entry.node ~= nil then
            if entityExists(entry.node) then
                delete(entry.node)
            end
            entry.node = nil
            if entry.requestId ~= nil then
                g_i3DManager:releaseSharedI3DFile(entry.requestId)
            end
        end
    end
    for _, sound in ipairs(active.sounds) do
        if sound.isOn then
            stopSample(sound.sample, 0, 0)
        end
        if entityExists(sound.node) then
            delete(sound.node)
        end
    end
    TCAuctionProps.active = nil
end

-- Sound ----------------------------------------------------------------------------------

-- The murmur at each of the scene's sound spots (a machine with a client).
function TCAuctionProps.addSounds(active, spots)
    if g_dedicatedServer ~= nil or not g_currentMission:getIsClient() or createAudioSource == nil then
        return
    end
    local config = TCAuctionProps.SOUND
    local filename = Utils.getFilename(config.filename, nil)
    if not fileExists(filename) then
        TCLog.info("TheContractor: auction crowd sound '%s' not found", filename)
        return
    end
    for i, spot in ipairs(spots or {}) do
        local holder = createTransformGroup("tcAuctionCrowdSound")
        link(getRootNode(), holder)
        local y = getTerrainHeightAtWorldPos(g_terrainNode, spot.x, 0, spot.z) + config.height
        setTranslation(holder, spot.x, y, spot.z)
        local source = createAudioSource("tcAuctionCrowd" .. i, filename, config.radius, config.innerRadius,
            config.volume, 0)
        if source ~= nil and source ~= 0 then
            link(holder, source)
            local sample = getAudioSourceSample(source)
            if sample ~= nil and sample ~= 0 then
                setSampleGroup(sample, AudioGroup.ENVIRONMENT)
                table.insert(active.sounds, { node = holder, source = source, sample = sample, isOn = false })
            else
                delete(holder)
            end
        else
            delete(holder)
        end
    end
end

-- The murmur on (a looped sample, played and stopped) while people are
-- about, as loud as the share of them there (TCAuctionCrowd's hours; full
-- for a crowd without them).
local function updateSounds(active)
    local crowd = TCAuctionCrowd.active
    local share = crowd ~= nil and (crowd.share or 1) or 0
    local isOn = share > 0.1
    local volume = TCAuctionProps.SOUND.volume * math.min(1, share)
    for _, sound in ipairs(active.sounds) do
        if sound.isOn ~= isOn then
            sound.isOn = isOn
            if isOn then
                playSample(sound.sample, 0, volume, 0, 0, 0)
            else
                stopSample(sound.sample, 0, 0)
            end
        end
        if isOn and math.abs((sound.volume or 0) - volume) > 0.01 then
            sound.volume = volume
            setSampleVolume(sound.sample, volume)
        end
    end
end

-- Late props (182) ------------------------------------------------------------------------

-- What the late props come from, cheap to read every frame: the show's
-- livestock, with its pens, while the site's dressed as the show (the
-- animals in their pens and their rosettes, TCShowScene.layOutPens; 188:
-- the breeders' and the ring's, ShowLivestock:getDisplay), or nil; and its
-- version, which changes whenever any of it does (the livestock's
-- penVersion, the breeders' version).
function TCAuctionProps.getLateSource(scene)
    if not TCShowScene.isShowDressing(scene) then
        return nil, nil
    end
    local tc = g_currentMission.TheContractor
    local livestock = tc.ShowLivestock
    if livestock == nil then
        return nil, nil
    end
    local breeders = tc.BreedersPen
    return livestock, string.format("%d:%d", livestock.penVersion or 0, breeders ~= nil and breeders.version or 0)
end

-- Takes one late prop away (its node deleted, a load on its way deleting
-- itself when it lands).
local function dropLateEntry(active, entry)
    entry.dropped = true
    if active.loading == entry then
        active.loading = nil
    end
    TCShowAnimalAnimation.release(entry)
    if entry.node ~= nil then
        if entityExists(entry.node) then
            delete(entry.node)
        end
        entry.node = nil
        if entry.requestId ~= nil then
            g_i3DManager:releaseSharedI3DFile(entry.requestId)
        end
    end
end

-- The late props follow their source: each one put up after the scene's
-- (on the end of the queue, so nothing else reloads), and when the source
-- changes, only those whose key's gone are taken away and only new ones
-- added (an animal coming to its pen doesn't reload the others).
local function updateLateProps(active, scene)
    local source, version = TCAuctionProps.getLateSource(scene)
    if source == active.lateSource and version == active.lateVersion then
        return
    end
    active.lateSource, active.lateVersion = source, version
    local wanted = {}
    local props = source ~= nil and TCShowScene.layOutPens(scene, source.pens,
        source.getDisplay ~= nil and source:getDisplay() or nil) or {}
    for _, prop in ipairs(props) do
        if isWanted(prop) then
            wanted[prop.key] = prop
        end
    end
    local have = {}
    for i = #active.entries, 1, -1 do
        local entry = active.entries[i]
        if entry.late then
            if wanted[entry.prop.key] ~= nil then
                have[entry.prop.key] = true
            else
                dropLateEntry(active, entry)
                table.remove(active.entries, i)
            end
        end
    end
    active.next = math.min(active.next, #active.entries + 1)
    local added = 0
    for key, prop in pairs(wanted) do
        if not have[key] then
            table.insert(active.entries, { prop = prop, late = true })
            added = added + 1
        end
    end
    if added > 0 then
        TCLog.info("TheContractor: show pens: %d prop(s) to load", added)
    end
end

-- Every machine, every frame: the props follow the site's scene (rebuilt
-- when its seed changes or it goes), loaded one at a time.
function TCAuctionProps.update(dt)
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    local site = tc ~= nil and tc.AuctionSite or nil
    if site == nil then
        return
    end
    local scene = site:getScene()
    local active = TCAuctionProps.active
    local seed = scene ~= nil and scene.seed or nil
    local current = active ~= nil and active.seed or nil
    if seed ~= current then
        TCAuctionProps.build(scene)
        active = TCAuctionProps.active
    end
    if active ~= nil then
        updateLateProps(active, scene)
        loadNext(active)
        updateSounds(active)
    end
end

-- How the dressing's doing, for the console.
function TCAuctionProps.describe()
    local active = TCAuctionProps.active
    if active == nil then
        return "The auction site isn't dressed."
    end
    local loaded = 0
    for _, entry in ipairs(active.entries) do
        if entry.node ~= nil then
            loaded = loaded + 1
        end
    end
    return string.format("Auction site dressing: %d of %d props loaded, %d crowd sounds.", loaded,
        #active.entries, #active.sounds)
end

-- deleteMap.
function TCAuctionProps.reset()
    TCAuctionProps.clear()
    TCAuctionProps.carData = {}
    TCAuctionProps.reportedPaint = nil
end
