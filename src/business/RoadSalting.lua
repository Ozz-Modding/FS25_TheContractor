-- 278: the council's road salting. The morning before a day with snow in
-- the forecast, the local official (110) offers a route of road to salt to
-- every company, at most once a month (one roll of OFFER_CHANCE, on the
-- month's first such morning). One offer, a copy in each company's inbox,
-- the first to accept taking it, due by the end of the next day. Whether
-- the snow comes, settles or melts changes nothing: it's the spreading
-- that counts, never the snow (vanilla's salt only clears its thinnest
-- layer).
--
-- FS25_RedTape has a scheme of its own for this, so nothing's offered while
-- its schemes are on (isRedTapeSalting).
--
-- The route is a verge job's (222) with no verges: job.verge, its sections
-- a sample's length of the road's middle each, their points with no bands.
-- So its offers, save, stream, map lines, HUD, marker and section event are
-- TheContractorRoadsideVerges'; tell the two apart by the job's type. The
-- roads are TCVergeScan.scanRoads', one lane of each: no bridges, and none
-- with a field within FIELD_REACH, as salt takes the fertiliser off.
-- Longer than a verge job, being quicker work.
--
-- The work: SaltSpreader.processSaltSpreaderArea, called through, on every
-- machine. A section's done, for good, as a spreader of the job's farm
-- passes its middle with its salt on, within ROAD_REACH of the line (so in
-- either lane), at MAX_KMH or less. The server marks it; the machine
-- driving shows the warning when it's too fast.
-- The spreader and its salt are the company's own to bring; any will do.

TheContractorRoadSalting = {}
local TheContractorRoadSalting_mt = Class(TheContractorRoadSalting)

local RS = TheContractorRoadSalting

RS.JOB_TYPE = "roadSalting"
RS.MESSAGE_KIND = "roadSalting"
RS.NAMED_BODY_KEYS = { tc_salting_offerBody = true }

RS.OFFER_HOUR = 7
RS.OFFER_CHANCE = 0.6
-- Snow for at least this long tomorrow counts.
RS.MIN_SNOW_MS = 3600000

-- Metres of road, rolled from MIN_TARGET to MAX_TOTAL in TOTAL_STEP steps;
-- MIN_TOTAL is the least an offer settles for. Each half as much again as a
-- verge job's (222).
RS.MIN_TOTAL = 750
RS.MIN_TARGET = 1500
RS.MAX_TOTAL = 3000
RS.TOTAL_STEP = 50
-- Past the spreader's 5 m each side, for one driven in the road's lane.
RS.FIELD_REACH = 7

RS.RATE_PER_METRE = 2
RS.MIN_PAY = 1500

-- The salt the logbook puts down to a job, litres a metre of road salted: an
-- estimate, never measured, from one done in game (900 l over 1,950 m). The
-- base game's spreader at its full 10 m uses over twice that.
RS.SALT_FILL_TYPE = "ROADSALT"
RS.SALT_PER_METRE = 900 / 1950

RS.MAX_KMH = 21
RS.ROAD_REACH = 7
-- How much of a section, either side of its middle, counts as its middle.
RS.MIDDLE_SHARE = 0.5

local DAY_MS = 86400000

function RS.new()
    local self = setmetatable({}, TheContractorRoadSalting_mt)
    self.lastPeriodIndex = nil
    self.lastCentre = nil
    return self
end

function RS:register(inbox)
    inbox:registerMessageKind(RS.MESSAGE_KIND, {
        category = "job",
        endsWithJob = true,
        getArgs = function(message)
            return TheContractorInbox.getCustomerNamedArgs(message, RS.NAMED_BODY_KEYS)
        end,
    })
end

-- When --------------------------------------------------------------------------------

-- Whether the forecast has snow on a monotonic day (vanilla's own forecast,
-- as the player sees it).
function RS.isSnowForecast(weather, day)
    if weather == nil or weather.forecastItems == nil then
        return false
    end
    for _, item in ipairs(weather.forecastItems) do
        local object = weather:getWeatherObjectByIndex(item.season, item.objectIndex)
        if object ~= nil and object.weatherType == WeatherType.SNOW then
            local start = (item.startDay - day) * DAY_MS + item.startDayTime
            local overlap = math.min(DAY_MS, start + item.duration) - math.max(0, start)
            if overlap >= RS.MIN_SNOW_MS then
                return true
            end
        end
    end
    return false
end

-- Whether FS25_RedTape offers its own road snow clearing.
function RS.isRedTapeSalting()
    local redTape = g_currentMission.RedTape
    local schemes = redTape ~= nil and redTape.settings ~= nil and redTape.SchemeSystem or nil
    return schemes ~= nil and schemes.isEnabled ~= nil and schemes:isEnabled() == true
end

function RS:startHourlyTick()
    if g_currentMission:getIsServer() then
        g_messageCenter:subscribe(MessageType.HOUR_CHANGED, self.onHourChanged, self)
    end
end

function RS:stopHourlyTick()
    g_messageCenter:unsubscribe(MessageType.HOUR_CHANGED, self)
end

-- Server: the month's one roll, on its first morning with snow forecast
-- for the next day. A month RedTape has isn't used up by it.
function RS:onHourChanged(hour)
    local environment = g_currentMission.environment
    if (hour or environment.currentHour) ~= RS.OFFER_HOUR then
        return
    end
    local periodIndex = TCCalendar.getPeriodIndex()
    if self.lastPeriodIndex == periodIndex or
            not RS.isSnowForecast(environment.weather, environment.currentMonotonicDay + 1) or
            RS.isRedTapeSalting() then
        return
    end
    self.lastPeriodIndex = periodIndex
    if math.random() >= RS.OFFER_CHANCE then
        TCLog.info("TheContractor: road salting: snow tomorrow, but the council's seeing to it this month")
        return
    end
    local text, offered = self:makeOffer()
    if not offered then
        TCLog.info("TheContractor: %s", text)
    end
end

-- The route ---------------------------------------------------------------------------

function RS.rollTarget(random)
    local steps = math.floor((RS.MAX_TOTAL - RS.MIN_TARGET) / RS.TOTAL_STEP)
    return RS.MIN_TARGET + math.min(steps, math.floor((random or math.random)() * (steps + 1))) * RS.TOTAL_STEP
end

-- RoadsideVerges.buildSegments' getBands: {} (in the segment, no bands) for
-- a road sample that will do.
function RS.getSampleBands(sample)
    if sample.bridge or sample.duplicate or sample.nearField then
        return nil
    end
    return {}
end

-- The segments' sections: one for each stretch between two samples.
function RS.splitSections(segments)
    local sections = {}
    for _, segment in ipairs(segments) do
        for i = 1, #segment.points - 1 do
            local points = {}
            for j = i, i + 1 do
                local point = segment.points[j]
                table.insert(points, { x = point.x, z = point.z, dirX = point.dirX, dirZ = point.dirZ })
            end
            table.insert(sections, { points = points, done = false })
        end
    end
    return sections
end

-- The route for an offer from the roads now, or nil and why not.
function RS:findRoute(random)
    local RV = TheContractorRoadsideVerges
    local samples = TCVergeScan.scanRoads(RS.FIELD_REACH)
    TCVergeScan.markLaneDuplicates(samples)
    local segments = RV.buildSegments(samples, nil, nil, { getBands = RS.getSampleBands, gapSamples = 0 })
    if #segments == 0 then
        return nil, "no road clear of the fields"
    end
    local chosen, metres, centre = RV.pickBestArea(segments, RV.getCentreOrder(segments, self.lastCentre, random),
        RS.rollTarget(random), RS.MIN_TOTAL)
    if chosen == nil then
        return nil, string.format("no %d m of road within %d m of a point", RS.MIN_TOTAL, RV.AREA_RADIUS)
    end
    return { metres = metres, sections = RS.splitSections(chosen), centre = centre, segmentCount = #chosen,
        travelMetres = RV.getTravelMetres(chosen) }
end

-- Before TCEconomyScale. The driving between stretches at 222's rate.
function RS.getPrice(metres, payMultiplier, travelMetres)
    return math.floor((math.max(RS.MIN_PAY, RS.RATE_PER_METRE * metres) +
        TheContractorRoadsideVerges.TRAVEL_RATE_PER_METRE * (travelMetres or 0)) * (payMultiplier or 1))
end

-- Server: the council's offer to every company. Returns the text to log
-- (or print), and whether it went out.
function RS:makeOffer(random)
    local tc = g_currentMission.TheContractor
    if #TheContractorRoadsideVerges.getCompanies(RS.JOB_TYPE) == 0 then
        return "Road salting: no company to offer it to", false
    end
    local found, reason = self:findRoute(random)
    if found == nil then
        return "Road salting: no offer, " .. reason, false
    end
    local field = TheContractorRoadsideVerges.findNearestField(found.centre.x, found.centre.z)
    if field == nil then
        return "Road salting: no offer, no field to name it by", false
    end
    self.lastCentre = { x = found.centre.x, z = found.centre.z }
    local price = RS.getPrice(found.metres, tc.Settings:getJobPayMultiplier(), found.travelMetres)
    local deadlineDay = g_currentMission.environment.currentMonotonicDay + 1
    local offerId, jobIds = tc.RoadsideVerges:postOffer({ jobType = RS.JOB_TYPE, messageKind = RS.MESSAGE_KIND,
        titleKey = "tc_salting_offerTitle", bodyKey = "tc_salting_offerBody", field = field, price = price,
        deadlineDay = deadlineDay, metres = found.metres, sections = found.sections })
    local text = string.format("Road salting offered (offer %d): %d m of road in %d sections (%d segments, %.0f m between them) near field %s, around (%.0f, %.0f), %.0f, due day %d, jobs %s",
        offerId, found.metres, #found.sections, found.segmentCount, found.travelMetres, field:getName(),
        found.centre.x, found.centre.z, price, deadlineDay, table.concat(jobIds, ", "))
    TCLog.info("TheContractor: %s", text)
    return text, true
end

-- The work ----------------------------------------------------------------------------

local function isUnderWay(job)
    return job.verge ~= nil and job.jobType == RS.JOB_TYPE and
        (job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS)
end

-- Whether (x, z) is at a section's middle, near enough its road.
function RS.isAtSection(section, x, z)
    local a, b = section.points[1], section.points[#section.points]
    local dx, dz = b.x - a.x, b.z - a.z
    local length = math.sqrt(dx * dx + dz * dz)
    if length < 0.001 then
        return false
    end
    local along = ((x - a.x) * dx + (z - a.z) * dz) / length
    local across = math.abs((x - a.x) * dz - (z - a.z) * dx) / length
    return across <= RS.ROAD_REACH and math.abs(along - length * 0.5) <= length * RS.MIDDLE_SHARE * 0.5
end

-- Every machine: a spreader of farmId's has its salt on at (x, z). Marks
-- the undone sections there (server). Returns whether it's on one but going
-- too fast for it to count.
function RS.onSaltSpread(farmId, x, z, kmh)
    local tc = g_currentMission.TheContractor
    local farmJobs = tc ~= nil and tc.Jobs ~= nil and tc.Jobs.jobsByFarm[farmId] or nil
    local isTooFast = false
    for _, job in pairs(farmJobs or {}) do
        if isUnderWay(job) then
            for index, section in ipairs(job.verge.sections) do
                if not section.done and RS.isAtSection(section, x, z) then
                    if kmh > RS.MAX_KMH then
                        isTooFast = true
                    elseif g_currentMission:getIsServer() then
                        TheContractorRoadsideVerges.applySectionDone(farmId, job.id, index)
                        if g_server ~= nil then
                            g_server:broadcastEvent(TCVergeSectionEvent.new(farmId, job.id, index))
                        end
                    end
                end
            end
        end
    end
    return isTooFast
end

-- SaltSpreader:processSaltSpreaderArea, on the spreader.
function RS.processSaltSpreaderArea(spreader, superFunc, workArea, ...)
    local spec = spreader.spec_saltSpreader
    if g_currentMission.TheContractor ~= nil and workArea ~= nil and workArea.start ~= nil and
            workArea.width ~= nil and spec ~= nil and spreader:getFillUnitFillLevel(spec.fillUnitIndex) > 0 then
        local xs, _, zs = getWorldTranslation(workArea.start)
        local xw, _, zw = getWorldTranslation(workArea.width)
        local isTooFast = RS.onSaltSpread(spreader:getOwnerFarmId(), (xs + xw) * 0.5, (zs + zw) * 0.5,
            spreader:getLastSpeed())
        if isTooFast and spreader:getIsActiveForInput(true) then
            g_currentMission:showBlinkingWarning(string.format(g_i18n:getText("tc_salting_tooFast"),
                string.format("%d %s", math.floor(g_i18n:getSpeed(RS.MAX_KMH)), g_i18n:getSpeedMeasuringUnit())), 1000)
        end
    end
    return superFunc(spreader, workArea, ...)
end

-- At source time, before the vehicle types take the function (as RedTape's,
-- which calls through too).
if SaltSpreader ~= nil and not SaltSpreader.tcSaltingHookInstalled and
        SaltSpreader.processSaltSpreaderArea ~= nil then
    SaltSpreader.processSaltSpreaderArea = Utils.overwrittenFunction(SaltSpreader.processSaltSpreaderArea,
        RS.processSaltSpreaderArea)
    SaltSpreader.tcSaltingHookInstalled = true
end

-- TCJobProgress (server).
function RS.getJobCompletion(job)
    if job.verge == nil then
        return 0
    end
    return TheContractorRoadsideVerges.getCompletion(job.verge, TCJobProgress.getSuccessFactor())
end

-- Litres of salt the job's reckoned to have used, for the road salted so far.
function RS.getEstimatedSalt(job)
    local verge = job.verge
    if verge == nil or #verge.sections == 0 then
        return 0
    end
    local done = #verge.sections - TheContractorRoadsideVerges.getSectionsLeft(verge)
    return (verge.metres or 0) * done / #verge.sections * RS.SALT_PER_METRE
end

-- Save and sync -----------------------------------------------------------------------

function RS:saveToXmlFile(xmlFile)
    local key = TheContractor.SaveKey .. ".roadSalting"
    if self.lastPeriodIndex ~= nil then
        setXMLInt(xmlFile, key .. "#lastPeriodIndex", self.lastPeriodIndex)
    end
    if self.lastCentre ~= nil then
        setXMLFloat(xmlFile, key .. "#lastX", self.lastCentre.x)
        setXMLFloat(xmlFile, key .. "#lastZ", self.lastCentre.z)
    end
end

function RS:loadFromXMLFile(xmlFile)
    local key = TheContractor.SaveKey .. ".roadSalting"
    if not hasXMLProperty(xmlFile, key) then
        return
    end
    self.lastPeriodIndex = getXMLInt(xmlFile, key .. "#lastPeriodIndex")
    local x, z = getXMLFloat(xmlFile, key .. "#lastX"), getXMLFloat(xmlFile, key .. "#lastZ")
    if x ~= nil and z ~= nil then
        self.lastCentre = { x = x, z = z }
    end
end

-- Nothing of its own goes to clients (the jobs carry their routes).
function RS:writeInitialClientState(streamId, connection)
end

function RS:readInitialClientState(streamId, connection)
end

-- Console -----------------------------------------------------------------------------

function RS.registerConsoleCommands()
    TCConsole.register("debug", "roadSalting", {
        args = "",
        description = "278: the council's road salting offered now, whatever the forecast",
        run = function(farmId, args)
            if #args > 0 then
                return false
            end
            local environment = g_currentMission.environment
            local text = g_currentMission.TheContractor.RoadSalting:makeOffer()
            return string.format("%s\nSnow forecast for tomorrow: %s. Red Tape's schemes on: %s.", text,
                RS.isSnowForecast(environment.weather, environment.currentMonotonicDay + 1) and "yes" or "no",
                RS.isRedTapeSalting() and "yes, so none's offered by itself" or "no")
        end,
    })
end
