-- The ready check (#112): each player's answer in the middle of their tile,
-- the answers kept for a few seconds once it ends, nothing on pets.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local READY, NOT, WAITING = "UI-LFG-ReadyMark-Raid", "UI-LFG-DeclineMark-Raid", "UI-LFG-PendingMark-Raid"
for _, a in ipairs({ READY, NOT, WAITING }) do WoW.atlases[a] = true end

party(3)
WoW.SetUnit("pet", { name = "Wolf" })
local GRF = loadAddon()
flush()
local F = GRF.Frames
local STAY = F.READY_STAY

-- The atlas a unit's tile shows, or nil.
local function shown(unit)
    local i = childFor(unit).readyIcon
    return i._shown and i._atlas or nil
end
-- What the client answers for everyone, nil = no check.
local function answers(player, p1, p2, p3)
    local U = WoW.units
    U.player.readyCheck, U.party1.readyCheck, U.party2.readyCheck, U.party3.readyCheck = player, p1, p2, p3
end

eq(shown("player"), nil, "no check: no icon")

-- It starts: the one who asked is ready, the others haven't answered.
answers("ready", "waiting", "waiting", "waiting")
WoW.fire("READY_CHECK", "Karuzo", 35)
eq(shown("player"), READY, "who asked is ready")
eq(shown("party1"), WAITING, "the others are waited for")

-- Answers.
answers("ready", "ready", "notready", "waiting")
WoW.fire("READY_CHECK_CONFIRM", "party1", true)
WoW.fire("READY_CHECK_CONFIRM", "party2", false)
eq(shown("party1"), READY, "a yes")
eq(shown("party2"), NOT, "a no")
eq(shown("party3"), WAITING, "no answer yet")

-- It ends, and the client has forgotten the answers: ours stay, and someone
-- who never answered is not ready.
answers()
WoW.fire("READY_CHECK_FINISHED", false)
eq(shown("party1"), READY, "the yes stays once it ends")
eq(shown("party2"), NOT, "the no too")
eq(shown("party3"), NOT, "no answer is not ready")

-- A roster change in those seconds: the answer follows the person.
local U = WoW.units
U.party1, U.party2 = U.party2, U.party1
WoW.fire("GROUP_ROSTER_UPDATE"); flush()
eq(shown("party1"), NOT, "party1 is now the one who said no")
eq(shown("party2"), READY, "and party2 the one who said yes")
WoW.step(STAY - 1)
eq(shown("party2"), READY, "still there before the time is up")
WoW.step(2)
eq(shown("party2"), nil, "then gone")
eq(shown("party3"), nil, "everywhere")

-- A second check inside those seconds: the first one's timer doesn't end it.
answers("ready", "waiting", "waiting", "waiting")
WoW.fire("READY_CHECK", "Karuzo", 35)
WoW.fire("READY_CHECK_FINISHED", true)
WoW.step(STAY - 2)
WoW.fire("READY_CHECK", "Karuzo", 35)
eq(shown("party1"), WAITING, "a new check starts over")
answers()
WoW.fire("READY_CHECK_FINISHED", false)
WoW.step(4)
eq(shown("party1"), NOT, "the first check's timer leaves the second's answers alone")
WoW.step(STAY)
eq(shown("party1"), nil, "its own ends them")
answers("ready", "waiting", "waiting", "waiting")
WoW.fire("READY_CHECK", "Karuzo", 35)
eq(shown("party1"), WAITING, "a third check")

-- The group ends during the check, with no end event: the roster clears it.
answers()
WoW.fire("GROUP_ROSTER_UPDATE"); flush()
eq(shown("player"), nil, "no check left: no icon")

-- A /reload during a check: no start was seen, the next answer shows it.
WoW.fire("READY_CHECK_FINISHED", false)
WoW.step(STAY + 1)
answers("ready", "ready", "waiting", "waiting")
WoW.fire("READY_CHECK_CONFIRM", "party1", true)
eq(shown("party1"), READY, "an answer without a start shows")
eq(shown("party2"), WAITING, "with the others' state")

-- A secret answer is unknown: no icon, no failure.
WoW.secretFields = { readyCheck = true }
WoW.fire("READY_CHECK_CONFIRM", "party1", true)
eq(shown("party1"), nil, "a secret answer shows nothing")
WoW.secretFields = {}

-- In combat: nothing protected is touched.
WoW.enterCombat()
WoW.blocked = {}
WoW.fire("READY_CHECK", "Karuzo", 35)
eq(shown("party1"), READY, "it works in combat")
eq(#WoW.blocked, 0, "touching nothing protected")
WoW.leaveCombat()

-- Pets never show one, whatever the client says about them.
local pet
for _, c in ipairs(GRF.Header.petChildren) do pet = pet or c end
check(pet and pet.isPet and pet.readyIcon, "a pet tile")
GRF.Engine.SetUnit(pet, "pet")
WoW.units.pet.readyCheck = "waiting"
WoW.fire("READY_CHECK", "Karuzo", 35)
check(not pet.readyIcon._shown, "a pet tile shows no answer")

-- The icon: centred, above the indicators, sized with the tile.
local t = childFor("party1")
eq(t.readyIcon._points[1][1], "CENTER", "centred")
check(t.readyIcon:GetParent():GetFrameLevel() > t.body:GetFrameLevel() + 100, "above every indicator")
eq(t.readyIcon:GetWidth(), F.ReadySize(t:GetHeight()), "sized with the tile")
eq(F.ReadySize(60), 27, "27 at the group layout's 60")
eq(F.ReadySize(36), 16, "never under 16")

eq(next(GRF.paintFailures), nil, "nothing failed")

-- A /reload during a check nobody answers any more (Codex on #113): the
-- client still holds the answers, and no start or confirm event comes.
WoW.reset()
GlassRaidFrames, GlassRaidFramesDB, GlassRaidFramesCharDB = nil, nil, nil
for _, a in ipairs({ READY, NOT, WAITING }) do WoW.atlases[a] = true end
party(3)
answers("ready", "waiting", "notready", "waiting")
GRF = loadAddon({ initialLogin = false })
flush()
eq(shown("player"), READY, "after a /reload, a running check shows")
eq(shown("party1"), WAITING, "who hasn't answered")
eq(shown("party2"), NOT, "and who said no")
answers()
WoW.fire("READY_CHECK_FINISHED", false)
eq(shown("player"), READY, "it times out: the yes stays")
eq(shown("party1"), NOT, "no answer is not ready")
WoW.step(STAY + 1)
eq(shown("party1"), nil, "then gone")
eq(next(GRF.paintFailures), nil, "nothing failed after the /reload")
done("test_ready")
