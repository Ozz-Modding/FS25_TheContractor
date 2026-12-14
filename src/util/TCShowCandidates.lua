-- The careers stand's candidates at the show (195): the pure half, every
-- machine. TheContractorShowStands rolls them when the show's set out and
-- hires one on the server; TCShowCandidateWorld puts them round the careers
-- stand's gazebo and runs the talk with them.
--
-- A candidate tells a player about themselves in words, not the Staff
-- tab's numbers: what this works out is which words, from what every
-- machine has of a candidate (their stats are streamed with the pool, as
-- any candidate's):
--   Tractors (getTractors): each size they're rated on, in TIERS order,
--     with how at home they are on it (TRACTOR_BANDS by rating).
--   Work (getSkills): their best operation skills at GOOD_SKILL or over,
--     best first, at most MAX_SKILLS, each good or strong (STRONG_SKILL),
--     and how quick a worker they are (getSpeed, SPEED_BANDS).
--   Certificates (getCertificates): the ones they hold (054), in
--     TheContractorTraining.CERTIFICATION_KEYS' order.
--   Pay: what they ask (their salary: the stand's starter pay, held for
--     their first year).
--
-- Tested in tests/test_showCandidates.lua.

TCShowCandidates = {}

-- A tractor rating's band, by the most it covers.
TCShowCandidates.TRACTOR_BANDS = {
    { max = 3, key = "some" },
    { max = 6, key = "fair" },
    { max = 10, key = "lots" },
}
-- Work speed's.
TCShowCandidates.SPEED_BANDS = {
    { max = 3, key = "slow" },
    { max = 6, key = "steady" },
    { max = 10, key = "quick" },
}
-- An operation skill worth mentioning, and a strong one.
TCShowCandidates.GOOD_SKILL = 5
TCShowCandidates.STRONG_SKILL = 7
TCShowCandidates.MAX_SKILLS = 2

-- The band a rating's in (the last for anything over).
function TCShowCandidates.getBand(rating, bands)
    for _, band in ipairs(bands) do
        if (rating or 0) <= band.max then
            return band.key
        end
    end
    return bands[#bands].key
end

-- Each tractor size they've driven more than barely (213: over the floor
-- everyone has): { { tier, band } }, small first.
function TCShowCandidates.getTractors(tierCapability)
    local tractors = {}
    for _, tier in ipairs(TheContractorWorker.TIERS) do
        local rating = (tierCapability or {})[tier]
        if rating ~= nil and rating > TheContractorWorker.TIER_FLOOR then
            table.insert(tractors, { tier = tier, band = TCShowCandidates.getBand(rating, TCShowCandidates.TRACTOR_BANDS) })
        end
    end
    return tractors
end

-- Their best operation skills worth mentioning: { { skill, band ("good"
-- or "strong") } }, best first (ties in SKILLS' order).
function TCShowCandidates.getSkills(skills)
    local ranked = {}
    for index, skill in ipairs(TheContractorWorker.SKILLS) do
        local rating = (skills or {})[skill] or 0
        if rating >= TCShowCandidates.GOOD_SKILL then
            table.insert(ranked, { skill = skill, rating = rating, index = index })
        end
    end
    table.sort(ranked, function(a, b)
        if a.rating ~= b.rating then
            return a.rating > b.rating
        end
        return a.index < b.index
    end)
    local result = {}
    for i = 1, math.min(TCShowCandidates.MAX_SKILLS, #ranked) do
        local entry = ranked[i]
        table.insert(result, { skill = entry.skill,
            band = entry.rating >= TCShowCandidates.STRONG_SKILL and "strong" or "good" })
    end
    return result
end

function TCShowCandidates.getSpeed(workSpeed)
    return TCShowCandidates.getBand(workSpeed, TCShowCandidates.SPEED_BANDS)
end

-- The certificates they hold, as keys.
function TCShowCandidates.getCertificates(candidate)
    local certs = {}
    for _, cert in ipairs(TheContractorTraining.CERTIFICATION_KEYS or {}) do
        if candidate.certifications ~= nil and candidate.certifications[cert] then
            table.insert(certs, cert)
        end
    end
    return certs
end

-- Where each candidate stands (pure): candidates (the show's, Staff:
-- getShowCandidates) against the scene's places (TCShowStands.getPlaces'
-- third). Returns { { candidate, place } }; one whose spot's past the
-- places (a narrower showground than they were rolled for) has none.
function TCShowCandidates.getPlaces(candidates, places)
    local result = {}
    for _, candidate in ipairs(candidates) do
        local place = places[candidate.showSpot or 0]
        if place ~= nil then
            table.insert(result, { candidate = candidate, place = place })
        end
    end
    return result
end
