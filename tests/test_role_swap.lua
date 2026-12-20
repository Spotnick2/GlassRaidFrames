-- A dual spec swap (#116): the talent reads made on the swap's own events keep
-- the old role, so the role is read again a little after the last of them.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

-- The two configs measured on 71542 (FOREVER-PROBE item 9): points per tree.
local HEAL, SHADOW = 813065, 11057969
local POINTS = { [HEAL] = { 17, 34, 0 }, [SHADOW] = { 14, 3, 34 } }
local XS = { 1020, 5020, 9080 }
local active = SHADOW   -- nil: the talent API doesn't answer
local reads = 0
rawset(_G, "C_ClassTalents", { GetActiveConfigID = function() reads = reads + 1; return active end })
rawset(_G, "C_Traits", {
    ConfigHasStagedChanges = function() return false end,
    GetConfigInfo = function(id) return { ID = id, treeIDs = { 1114 } } end,
    GetTreeNodes = function() return { 1, 2, 3 } end,
    GetNodeInfo = function(config, i)
        return { ID = i, posX = XS[i], posY = 2130, isVisible = true, currentRank = POINTS[config][i] }
    end,
})
local function swapEvents()
    for _, e in ipairs({ "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_TALENT_UPDATE" }) do
        WoW.fire(e)
    end
end

party(1)
GlassRaidFramesCharDB = { role = "auto", talentRole = "CASTER" }
local GRF = loadAddon()
WoW.fire("PLAYER_TALENT_UPDATE")
WoW.advance(10)
eq(GRF.role, "CASTER", "logged in as Shadow")
newChat()

-- The events come while the client still answers with the old config.
swapEvents()
eq(GRF.role, "CASTER", "on the events: still the old answer")
active = HEAL
WoW.advance(1)
eq(GRF.role, "HEALER", "read again after the swap: healer, with no other event")
eq(GRF.char.talentRole, "HEALER", "and remembered")
local lines = 0
for _, l in ipairs(newChat()) do if l:find("role: healer (talents)", 1, true) then lines = lines + 1 end end
WoW.advance(10)
for _, l in ipairs(newChat()) do if l:find("role:", 1, true) then lines = lines + 1 end end
eq(lines, 1, "said once")

-- Or with no answer at all, and slower to settle: the second re-check.
active = nil
swapEvents()
WoW.advance(2)
eq(GRF.role, "HEALER", "no answer keeps the remembered role")
active = SHADOW
WoW.advance(2)
eq(GRF.role, "CASTER", "the later re-check catches a slow swap")
WoW.advance(10)

-- In combat the role is known at once and applied after it.
swapEvents()
WoW.enterCombat()
active = HEAL
WoW.advance(1)
eq(GRF.role, "HEALER", "re-checked in combat")
eq(#WoW.blocked, 0, "nothing protected touched")
WoW.leaveCombat()
WoW.advance(10)

-- A burst of events costs one set of re-checks, not one per event.
swapEvents(); swapEvents()
reads = 0
WoW.advance(10)
eq(reads, #GRF.Role.RECHECK, "only the last event's re-checks run")

-- A pick made before the re-check stays, and isn't argued with.
swapEvents()
GRF.Settings.SetRole("tank")
newChat()
WoW.advance(10)
eq(GRF.role, "TANK", "the re-check leaves a pick alone")
eq(#newChat(), 0, "silently")
check(next(GRF.paintFailures) == nil, "no failures recorded")
done("test_role_swap")
