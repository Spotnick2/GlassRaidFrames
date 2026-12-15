-- A role picked by hand wins over the talents, but a respec that disagrees
-- with the pick says so, once (#106: a Shadow priest kept a forgotten healer
-- pick and its keys over every unit frame).
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

-- The measured canvas (FOREVER-PROBE item 9), as in test_role_copy.lua.
local COLUMNS = { { 1020, 1620, 2220, 2820 }, { 5020, 5620, 6220, 6820 }, { 9080, 9680, 10280, 10880 } }
local ranks = { 0, 0, 0 }
local readable = true   -- false: the talent API doesn't answer (loading screen)
local staged = false    -- true: `ranks` holds points placed but not applied

local function nodes()
    local list, info = {}, {}
    local id = 100
    for tree, xs in ipairs(COLUMNS) do
        for i, x in ipairs(xs) do
            id = id + 1
            list[#list + 1] = id
            info[id] = { ID = id, posX = x, posY = 2130 + 600 * i, isVisible = true,
                         currentRank = (i == 1) and ranks[tree] or 0 }
        end
    end
    return list, info
end
rawset(_G, "C_ClassTalents", { GetActiveConfigID = function() return readable and 88388 or nil end })
rawset(_G, "C_Traits", {
    ConfigHasStagedChanges = function() return staged end,
    GetConfigInfo = function(id) return { ID = id, treeIDs = { 1114 } } end,
    GetTreeNodes = function() return (nodes()) end,
    GetNodeInfo = function(_, nodeID) local _, info = nodes(); return info[nodeID] end,
})

local WARN = "role: healer %(picked%), your talents say caster%. /grf role auto to follow them%."
local function said(pattern)
    local n = 0
    for _, line in ipairs(newChat()) do
        if line:find(pattern) then n = n + 1 end
    end
    return n
end
local function anyChat() return #newChat() end

-- A priest who picked healer, logging in as Holy: nothing to say.
party(1)
ranks = { 0, 9, 0 }
GlassRaidFramesCharDB = { role = "HEALER", talentRole = "HEALER" }
local GRF = loadAddon()
WoW.fire("PLAYER_TALENT_UPDATE")
eq(GRF.role, "HEALER", "the pick")
eq(anyChat(), 0, "login: nothing said")

-- Respec to Shadow: the pick stays, and one line says the talents disagree.
ranks = { 0, 0, 9 }
WoW.fire("PLAYER_TALENT_UPDATE")
eq(GRF.role, "HEALER", "the pick still wins over Shadow")
eq(said(WARN), 1, "one line: picked healer, talents say caster, how to follow them")
eq(GRF.char.talentRole, "CASTER", "talentRole follows the talents under a pick")
-- The other talent events of the same respec say nothing more.
for _, e in ipairs({ "TRAIT_CONFIG_UPDATED", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE" }) do
    WoW.fire(e)
end
eq(anyChat(), 0, "once per change, not once per talent event")

-- Back to Holy: the talents agree with the pick, nothing to say.
ranks = { 0, 9, 0 }
WoW.fire("PLAYER_TALENT_UPDATE")
eq(anyChat(), 0, "talents agreeing with the pick: nothing said")
-- Shadow again is a new change: said again.
ranks = { 0, 0, 9 }
WoW.fire("PLAYER_TALENT_UPDATE")
eq(said(WARN), 1, "a new respec away from the pick is said again")

-- The pick itself is the player's choice: never warned, whatever the talents.
GRF.Settings.SetRole("caster")
GRF.Settings.SetRole("healer")
eq(GRF.role, "HEALER", "picked healer again, as Shadow")
eq(said("talents say"), 0, "picking says nothing about the talents")
WoW.fire("PLAYER_TALENT_UPDATE")
eq(anyChat(), 0, "and the next talent event with the same talents neither")

-- auto: the talents decide, as before; the pick's line never shows.
GRF.Settings.SetRole("auto")
eq(GRF.role, "CASTER", "auto: Shadow is caster")
ranks = { 0, 9, 0 }
WoW.fire("PLAYER_TALENT_UPDATE")
eq(GRF.role, "HEALER", "auto follows a respec")
eq(said("talents say"), 0, "no picked line under auto")
-- Picking healer as Shadow, straight from auto: the player's choice, silent.
ranks = { 0, 0, 9 }
WoW.fire("PLAYER_TALENT_UPDATE")
eq(GRF.role, "CASTER", "auto: Shadow again")
newChat()
GRF.Settings.SetRole("healer")
eq(GRF.role, "HEALER", "picked healer as Shadow")
eq(said("talents say"), 0, "a pick against the talents says nothing")
-- The same after a respec under auto: the answer from before auto isn't
-- compared with it (auto doesn't record the talents).
GRF.Settings.SetRole("auto")
ranks = { 0, 9, 0 }
WoW.fire("PLAYER_TALENT_UPDATE")
eq(GRF.role, "HEALER", "auto: Holy")
newChat()
GRF.Settings.SetRole("caster")
eq(GRF.role, "CASTER", "picked caster as Holy")
eq(said("talents say"), 0, "nor does a pick after a respec under auto")

-- A /reload after a respec made under the pick: the first answer is only
-- recorded (the talent API settles during login), even when it disagrees.
GlassRaidFrames = nil   -- a fresh session, not the old one's state
WoW.reset()
party(1)
ranks = { 0, 0, 9 }
readable = false
GlassRaidFramesCharDB = { role = "HEALER", talentRole = "HEALER" }
GRF = loadAddon()
WoW.fire("PLAYER_TALENT_UPDATE")
eq(GRF.role, "HEALER", "the pick, the talent API still silent")
eq(GRF.char.talentRole, "HEALER", "nothing to record without an answer")
readable = true
WoW.fire("PLAYER_TALENT_UPDATE")
eq(anyChat(), 0, "the first readable answer after a load is only recorded")
eq(GRF.char.talentRole, "CASTER", "(it is recorded)")
ranks = { 0, 9, 0 }
WoW.fire("PLAYER_TALENT_UPDATE")
eq(anyChat(), 0, "then Holy agrees with the pick")
ranks = { 0, 0, 9 }
WoW.fire("PLAYER_TALENT_UPDATE")
eq(said(WARN), 1, "and Shadow again disagrees: said")

-- Points placed in the talent window but not applied aren't a respec (Codex
-- on #107): currentRank already counts them.
ranks = { 0, 9, 0 }
WoW.fire("PLAYER_TALENT_UPDATE")
newChat()
ranks, staged = { 0, 0, 9 }, true
GRF.Settings.SetRole("healer")
WoW.fire("PLAYER_TALENT_UPDATE")
eq(said("talents say"), 0, "Shadow placed, not applied: neither the pick nor an event warns")
eq(GRF.char.talentRole, "HEALER", "and the saved talent role stays the applied one")
staged = false   -- Apply
WoW.fire("TRAIT_CONFIG_UPDATED")
eq(said(WARN), 1, "applied: the respec's warning wasn't used up")
eq(GRF.char.talentRole, "CASTER", "and the saved talent role follows")
ranks, staged = { 0, 9, 0 }, true
GRF.Settings.SetRole("healer")
ranks, staged = { 0, 0, 9 }, false   -- discard
WoW.fire("PLAYER_TALENT_UPDATE")
eq(said("talents say"), 0, "placed then discarded: nothing said")
eq(GRF.char.talentRole, "CASTER", "nothing saved")

-- A pick made before the respec's event reaches us: the choice is recorded
-- silently, and the event that follows has nothing new.
ranks = { 0, 9, 0 }
WoW.fire("PLAYER_TALENT_UPDATE")
newChat()
ranks = { 0, 0, 9 }
GRF.Settings.SetRole("healer")
WoW.fire("PLAYER_TALENT_UPDATE")
eq(said("talents say"), 0, "a pick is quiet, even the first to see new talents")

-- Under auto, placed points don't switch the role either; applying them does.
ranks = { 0, 9, 0 }
WoW.fire("PLAYER_TALENT_UPDATE")
GRF.Settings.SetRole("auto")
eq(GRF.role, "HEALER", "auto: Holy")
ranks, staged = { 0, 0, 9 }, true
WoW.fire("PLAYER_TALENT_UPDATE")
eq(GRF.role, "HEALER", "auto: Shadow placed, not applied, changes nothing")
staged = false
WoW.fire("TRAIT_CONFIG_UPDATED")
eq(GRF.role, "CASTER", "auto: applied, the role follows")

check(next(GRF.paintFailures) == nil, "no failures recorded")
done("test_role_pick")
