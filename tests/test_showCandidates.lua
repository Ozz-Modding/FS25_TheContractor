-- 195: the careers stand's candidates at the show, the pure half: which
-- words a candidate's stats come out as (tractor sizes and how at home
-- they are, their best operation skills, their pace, their certificates),
-- where each stands, and every text a talk with one can use.
--
-- The real Worker (its tiers and skills) and TCShowCandidates; Training's
-- certificates faked.

local function setup()
    local world = stubs.install()
    world:load("src/business/Worker.lua")
    world:load("src/util/TCShowStands.lua")
    world:load("src/util/TCShowCandidates.lua")
    TheContractorTraining = { CERTIFICATION_KEYS = { "spraying", "welding" } }
    return world
end

test("each tractor size they're rated on, small first, with how at home they are", function()
    setup()
    local tractors = TCShowCandidates.getTractors({ large = 2, small = 9, medium = 5 })
    assertEquals(#tractors, 3)
    assertEquals(tractors[1].tier, "small")
    assertEquals(tractors[1].band, "lots")
    assertEquals(tractors[2].tier, "medium")
    assertEquals(tractors[2].band, "fair")
    assertEquals(tractors[3].tier, "large")
    assertEquals(tractors[3].band, "some")
    assertEquals(#TCShowCandidates.getTractors({}), 0, "never driven")
    -- 213: a size at the floor everyone has isn't worth a mention.
    assertEquals(#TCShowCandidates.getTractors({ small = 6, medium = TheContractorWorker.TIER_FLOOR,
        large = TheContractorWorker.TIER_FLOOR }), 1, "only small")
    assertEquals(TCShowCandidates.getTractors({ small = 3 })[1].band, "some", "a band's top")
    assertEquals(TCShowCandidates.getTractors({ small = 4 })[1].band, "fair", "the next band's bottom")
end)

test("their best skills worth mentioning, best first, at most two, good or strong", function()
    setup()
    local skills = TCShowCandidates.getSkills({ harvesting = 5, baling = 8, grassland = 2, tillage = 7,
        seeding = 1, planting = 1, cropCare = 6, haulage = 1 })
    assertEquals(#skills, TCShowCandidates.MAX_SKILLS)
    assertEquals(skills[1].skill, "baling")
    assertEquals(skills[1].band, "strong")
    assertEquals(skills[2].skill, "tillage")
    assertEquals(skills[2].band, "strong")

    local even = TCShowCandidates.getSkills({ harvesting = 5, baling = 2, grassland = 5 })
    assertEquals(even[1].skill, "harvesting", "a tie in the skills' order")
    assertEquals(even[1].band, "good")
    assertEquals(even[2].skill, "grassland")
    assertEquals(#TCShowCandidates.getSkills({ harvesting = 4, baling = 3 }), 0, "nothing worth mentioning")
end)

test("their pace and their certificates", function()
    setup()
    assertEquals(TCShowCandidates.getSpeed(1), "slow")
    assertEquals(TCShowCandidates.getSpeed(5), "steady")
    assertEquals(TCShowCandidates.getSpeed(10), "quick")
    local certs = TCShowCandidates.getCertificates({ certifications = { welding = true, spraying = true } })
    assertEquals(table.concat(certs, ","), "spraying,welding", "in the certificates' order")
    assertEquals(#TCShowCandidates.getCertificates({ certifications = {} }), 0)
end)

test("each candidate at their own place, by spot, and none past the places", function()
    setup()
    local places = { { x = 1 }, { x = 2 } }
    local found = TCShowCandidates.getPlaces({ { id = 7, showSpot = 2 }, { id = 8, showSpot = 1 },
        { id = 9, showSpot = 3 } }, places)
    assertEquals(#found, 2)
    assertEquals(found[1].candidate.id, 7)
    assertEquals(found[1].place.x, 2)
    assertEquals(found[2].candidate.id, 8)
    assertEquals(found[2].place.x, 1)
end)

test("every text a talk with a candidate can use is there", function()
    setup()
    local keys = { "tc_showCandidate_optionHire", "tc_showCandidate_optionThink", "tc_showCandidate_optionBye",
        "tc_showCandidate_list" }
    for _, topic in ipairs({ "drive", "skills", "certs", "pay" }) do
        table.insert(keys, "tc_showCandidate_option_" .. topic)
    end
    for _, tier in ipairs(TheContractorWorker.TIERS) do
        table.insert(keys, "tc_showCandidate_tier_" .. tier)
    end
    for _, band in ipairs(TCShowCandidates.TRACTOR_BANDS) do
        table.insert(keys, "tc_showCandidate_drive_" .. band.key)
    end
    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        table.insert(keys, "tc_showCandidate_skillName_" .. skill)
    end
    for _, band in ipairs({ "good", "strong" }) do
        table.insert(keys, "tc_showCandidate_skill_" .. band)
    end
    for _, band in ipairs(TCShowCandidates.SPEED_BANDS) do
        table.insert(keys, "tc_showCandidate_speed_" .. band.key)
    end
    for _, key in ipairs(keys) do
        assertTrue(g_i18n:hasText(key), key)
    end
    for answer, name in pairs(TCShowStands.HIRE_LINES) do
        assertTrue(TCShowStands.LINES[name] ~= nil, "a line for every answer to a hire")
        assertEquals(TCShowStands.getAnswerLine(answer, TCShowStands.REQUEST.HIRE), name)
    end
end)
