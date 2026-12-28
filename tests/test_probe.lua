-- RaidProbe, a ForeverProbe module (#44): loaded on the host, driven through
-- /fp raid, its lines in the console and RaidProbeDB.log, never in chat.
-- Then its hover-key toggle (Codex review of PR #5): turning the mode off
-- must release a key a hovered tile still holds, and leaving a tile must
-- clean up whether or not the mode is still on.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

-- Override bindings, as the client keeps them: key -> owning frame.
local bound = {}
rawset(_G, "SetOverrideBindingClick", function(owner, _, key) bound[key] = owner end)
rawset(_G, "ClearOverrideBindings", function(owner)
    for key, o in pairs(bound) do if o == owner then bound[key] = nil end end
end)
-- The rest of what the probe touches on these paths (all in the 70009 dump).
rawset(_G, "GetTime", function() return 0 end)
rawset(_G, "C_Spell", { GetSpellName = function(id) return id == 2050 and "Lesser Heal" or nil end })
rawset(_G, "UnitGroupRolesAssigned", function() return "NONE" end)   -- captured by the secrets table at load

WoW.SetUnit("player", { name = "Karuzo", class = "PRIEST", player = true })
local FP = loadForeverProbe()
local function rprobe(s) SlashCmdList.FOREVERPROBE("raid " .. s) end
-- Its SavedVariables from an earlier session (the client sets them before ADDON_LOADED).
rawset(_G, "RaidProbeDB", { log = { "1.0 an earlier session's line" }, sessions = 2 })
local ns = {}
assert(loadfile("Tools/RaidProbe/RaidProbe.lua"))("RaidProbe", ns)
assert(loadfile("Tools/RaidProbe/Layout.lua"))("RaidProbe", ns)
assert(loadfile("Tools/RaidProbe/Audit.lua"))("RaidProbe", ns)
assert(loadfile("Tools/RaidProbe/Night.lua"))("RaidProbe", ns)
local T = ns._test
check(rawget(_G, "RaidProbe_test") == nil, "the test seam stays off _G")
check(rawget(SlashCmdList, "RAIDPROBE") == nil, "no /rprobe any more: /fp raid")
eq(FP.byCmd.raid, T.Probe, "/fp raid is RaidProbe")
WoW.fire("ADDON_LOADED", "RaidProbe")
eq(type(RaidProbeDB.log), "table", "the probe keeps its log in saved variables")
check(T.Probe.log == RaidProbeDB.log, "its ForeverProbe log is RaidProbeDB.log, bound at ADDON_LOADED")
eq(RaidProbeDB.sessions, 3, "it counts its loads")
local function consoleHas(pattern)
    for _, l in ipairs(FP.lines) do
        if l.m == "RaidProbe" and l.text:find(pattern) then return true end
    end
    return false
end
local function logHas(pattern)
    for _, l in ipairs(RaidProbeDB.log) do if l:find(pattern) then return true end end
    return false
end
check(consoleHas("session 3, build"), "the load line reaches the console")
check(logHas("session 3, build"), "and the saved log")
check(logHas("an earlier session's line"), "the earlier session's lines are kept")
check(not consoleHas("EARLY"), "the host was ready before RaidProbe's ADDON_LOADED")
check(not chatHas("session"), "nothing in chat")
local key = T.HOVER_KEY

local tile = CreateFrame("Button", "RaidProbe_party1", UIParent, "SecureUnitButtonTemplate")
tile.unit = "party1"
table.insert(T.order, tile)

local function enter() tile._scripts.OnEnter(tile) end
local function leave() tile._scripts.OnLeave(tile) end

-- On, hover: the key belongs to the tile.
T.hoverKeys()
check(T.P.hover, "hover keys on")
eq(tile:GetAttribute("spell-key8"), "Lesser Heal", "the tile casts the test spell on the virtual key8 button")
enter()
eq(bound[key], tile, "hovering binds the key to the tile")

-- Codex's sequence: turn the mode off while still hovering, then leave.
T.hoverKeys()
check(not T.P.hover, "hover keys off")
eq(bound[key], nil, "turning the mode off releases the key the hovered tile held")
leave()
eq(bound[key], nil, "leaving afterwards keeps it released")

-- Normal use: on, hover, leave.
T.hoverKeys()
enter()
eq(bound[key], tile, "hovering binds again once the mode is back on")
leave()
eq(bound[key], nil, "leaving releases the key")

-- Off: hovering binds nothing.
T.hoverKeys()
enter()
eq(bound[key], nil, "with the mode off, hovering binds nothing")

-- In combat the toggle is refused and changes nothing.
T.hoverKeys()
enter()
WoW.combat = true
T.hoverKeys()
check(T.P.hover, "the toggle is refused in combat")
eq(bound[key], tile, "and the key stays where it was")
WoW.combat = false

WoW.combat = false
leave()
T.hoverKeys()

-- The indicator probe (#19): every subcommand runs offline without touching an
-- unstubbed global or failing a call (the client parts are stubbed here).
rawset(_G, "C_Secrets", { GetSpellAuraSecrecy = function() return 0 end })
rawset(_G, "C_UnitAuras", {
    GetAuraDataByIndex = function(unit, i, filter)
        if i > 1 then return nil end
        return { name = "Renew", spellId = 139, sourceUnit = "player", duration = 15, auraInstanceID = 7 }
    end,
    IsAuraFilteredOutByInstanceID = function(unit, id, filter) return filter:find("RAID", 1, true) ~= nil end,
})
C_Spell.GetSpellSubtext = function() return "Rank 1" end
rawset(_G, "AnchorUtil", { FlowDirection = { Left = -1, Right = 1, Up = 1, Down = -1 } })
rawset(_G, "debugprofilestop", function() return 0 end)
-- A failed call is the host's Try line: "label: ERROR msg" or "label: MISSING".
local function failures()
    local n = 0
    for _, l in ipairs(FP.lines) do
        if l.m == "RaidProbe" and (l.text:find(": ERROR", 1, true) or l.text:find(": MISSING", 1, true)) then n = n + 1 end
    end
    return n
end
local before = failures()
for _, cmd in ipairs({ "ind", "ind party1", "ind reconf", "ind reconf", "ind src", "ind src party1", "ind state", "ind cost", "ind ids" }) do
    local ok, err = pcall(rprobe, cmd)
    check(ok, "/fp raid " .. cmd .. " runs: " .. tostring(err))
end
eq(failures() - before, 0, "no probe call failed")
eq(#T.P.indContainers, 8, "the panel has its 8 test containers")
eq(T.P.indUnit, "party1", "ind <unit> rebinds the panel")
check(consoleHas("RAID_IN_COMBAT=out"), "src reports which filters keep each aura")
check(consoleHas("cost: 40 tiles"), "cost reports its build")
check(consoleHas("state 6: slot 1 shown="), "state reports each stacked slot")
check(consoleHas("state 1: .* shown, .* hidden, .* unknown"), "state reports each row group")
check(logHas("cost: 40 tiles"), "the lines are saved too")

-- Codex review of #20: a secret shown state is unknown, never "hidden".
local hots = T.P.indByKey.RP_IND_HOTS
local frames = { { IsShown = function() return WoW.Secret("shown") end },
                 { IsShown = function() return WoW.Secret("shown") end },
                 { IsShown = function() return false end } }
local realCount, realFrame = hots.GetAuraGroupFrameCount, hots.GetAuraGroupFrame
hots.GetAuraGroupFrameCount = function() return #frames end
hots.GetAuraGroupFrame = function(_, _, i) return frames[i] end
rprobe("ind state")
check(consoleHas("state 1: 3 buttons: 0 shown, 1 hidden, 2 unknown"), "secret reads count as unknown, a plain false as hidden")
hots.GetAuraGroupFrameCount, hots.GetAuraGroupFrame = realCount, realFrame

-- The button look the client would apply (initializeFrame).
local button = CreateFrame("AuraButton", nil, UIParent, "CustomAuraButtonTemplate")
T.indButton(16, 30, { 1, 0, 0 }, UIParent)(button)
T.indButton(16)(button)
eq(failures() - before, 0, "the probe button initialiser runs cleanly")

-- A throwing call is reported, not raised: the host's Try contract.
rprobe("ind")   -- the panel exists; make one of its calls throw
local realSetUnit = T.P.indContainers[1].SetUnit
T.P.indContainers[1].SetUnit = function() error("boom") end
rprobe("ind party2")
T.P.indContainers[1].SetUnit = realSetUnit
check(failures() > before, "a throwing client call is logged as ERROR")

-- The command list, and clearing the log in place.
newChat()
rprobe("")
check(consoleHas("/fp raid <command>:") and consoleHas("  ind %- "), "/fp raid alone lists the commands")
local log = RaidProbeDB.log
rprobe("log clear")
check(RaidProbeDB.log == log, "log clear keeps the bound table")
eq(#log, 1, "and empties it in place, then logs the clear")
check(logHas("log cleared") and consoleHas("log cleared"), "the line after a clear is in both")
check(#WoW.chat == 0, "nothing reached chat")

-- worldkey (#63): a check passes only on a press that reached the key's
-- button, under lockdown for the combat steps (Codex P2 on #64: no press,
-- or none in combat, used to pass the fallback step).
C_Spell.IsSpellHarmful = function(id) return id == 589 end
C_Spell.IsSpellHelpful = function(id) return id == 2050 end
local realName = C_Spell.GetSpellName
C_Spell.GetSpellName = function(id) return (id == 589 or id == 594) and "Shadow Word: Pain" or realName(id) end
rawset(_G, "C_SpellBook", { IsSpellKnown = function(id) return id == 589 or id == 2050 end })
check(T.worldSetup(), "worldkey binds a harmful and a helpful key")
local fallback = T.worldCheck("harm", "other", true)
check(not fallback(), "no press: the in-combat fallback step fails")
local harmKey = _G["RaidProbeWorldKeyharm"]
harmKey:GetScript("PostClick")(harmKey, "LeftButton", false)
check(not fallback(), "a press out of combat: still fails")
WoW.combat = true
harmKey:GetScript("PostClick")(harmKey, "LeftButton", false)
check(fallback(), "a press in combat with nothing cast: passes")
check(not fallback(), "and the next step starts from zero presses")
-- Run #188 (rev 2 failed both): the bare name casts the highest rank (594),
-- and the owner's own heal came after it. Any cast of the step counts, at
-- any rank, and a failed one too (out of range: the macro chose the spell).
local cast = T.worldCheck("harm", "spell", true)
harmKey:GetScript("PostClick")(harmKey, "LeftButton", false)
WoW.fire("UNIT_SPELLCAST_SENT", "player", "Elder Mottled Boar", "guid-1", 594)
WoW.fire("UNIT_SPELLCAST_SENT", "player", "Karuzo Mistwalker", "guid-2", 2050)
check(cast(), "a press in combat that sent the key's spell at another rank, then a heal: passes")
harmKey:GetScript("PostClick")(harmKey, "LeftButton", false)
WoW.fire("UNIT_SPELLCAST_FAILED", "player", "guid-3", 594)
check(cast(), "a failed cast of the key's spell: the macro still chose it")
harmKey:GetScript("PostClick")(harmKey, "LeftButton", false)
WoW.fire("UNIT_SPELLCAST_SENT", "player", "Karuzo Mistwalker", "guid-4", 2050)
check(not cast(), "another spell only: the key's spell wasn't chosen")
check(fallback() == false, "and an empty step still fails")
WoW.combat = false
local outside = T.worldCheck("harm", "spell")
harmKey:GetScript("PostClick")(harmKey, "LeftButton", false)
WoW.combat = true
WoW.fire("UNIT_SPELLCAST_SENT", "player", "Elder Mottled Boar", "guid-5", 594)
WoW.combat = false
check(outside(), "an out-of-combat step accepts any cast")
WoW.combat = true
harmKey:GetScript("PostClick")(harmKey, "LeftButton", false)
WoW.combat = false
WoW.fire("UNIT_SPELLCAST_SENT", "player", "Elder Mottled Boar", "guid-6", 594)
WoW.combat = true
check(not cast(), "an in-combat step ignores a cast sent outside combat")
WoW.combat = false

-- The group layout (#69): Layout.lua joins the same module.
local L = ns._layout
check(L and FP.byCmd.raid == T.Probe, "Layout.lua is part of RaidProbe")
rprobe("")
check(consoleHas("  layout %- "), "/fp raid lists layout")
local A = L.LAYOUT

-- The size the client's configureChildren gives the plan's sets
-- (SecureGroupHeaders.lua:143-255): ceil(n/5) columns in a raid, a row in a party.
local function size(set, n, cw, ch)
    local w, h, cols, per = L.expectSize(set, n, cw or A.W, ch or A.H)
    return string.format("%gx%g %s/%s", w, h, tostring(cols), tostring(per))
end
eq(size(A.COLUMNS, 2), "96x126 1/2", "a 2-player raid: one column of 2")
eq(size(A.COLUMNS, 5), "96x324 1/5", "5: one column of 5")
eq(size(A.COLUMNS, 10), "198x324 2/5", "10: 2 columns")
eq(size(A.COLUMNS, 11), "300x324 3/5", "11: 3 columns")
eq(size(A.COLUMNS, 40), "810x324 8/5", "40: 8 columns")
eq(size(A.COLUMNS, 0), "96x0.1 0/0", "no cells: the header's minimum (a raid set)")
eq(size(A.ROW, 1), "96x60 1/1", "solo: one cell")
eq(size(A.ROW, 5), "504x60 1/5", "a party of 5: one row")
eq(size(A.ROW, 10), "504x126 2/5", "a raid of 10 in the party set: rows of 5 stacked")
eq(size(A.ROW, 0), "0.1x60 0/0", "no cells: the header's minimum (the party set)")
eq(size(A.PETS, 12, A.PET_W, A.PET_H), "134x316 2/10", "12 raid pets: columns of 10")

-- What the client lists for each set (both keep the other kind's attributes
-- on: GlassUI#30).
local group = { raid = false, inGroup = false, members = 0, sub = 0 }
WoW.raid = nil
rawset(_G, "IsInGroup", function() return group.inGroup end)
rawset(_G, "GetNumGroupMembers", function() return group.members end)
rawset(_G, "GetNumSubgroupMembers", function() return group.sub end)
eq(L.wantCells(A.ROW), 1, "solo: the row shows you")
eq(L.wantCells(A.COLUMNS), 1, "solo: the columns show you too")
group.inGroup, group.members, group.sub = true, 2, 1
eq(L.wantCells(A.ROW), 2, "a party of 2")
eq(L.wantCells(A.COLUMNS), 2, "and a party (a raid fallen back to one in combat)")
-- showSolo is the player's setting: off, showParty still lists the party.
local noSolo = setmetatable({ showSolo = false }, { __index = A.COLUMNS })
eq(L.wantCells(noSolo), 2, "the columns list a party with show-solo off")

-- The build: 40 cells, 40 raid pets, five party pets under the first five
-- cells, the pet header on the grid's right edge, the driver registered.
local drivers = {}
rawset(_G, "RegisterStateDriver", function(f, state, values) drivers[#drivers + 1] = { f, state, values } end)
rawset(_G, "SecureCmdOptionParse", function() return "show" end)
UIParent._width, UIParent._height = 1920, 1080
check(L.build(), "the layout builds out of combat")
local LP = L.LP
eq(#LP.cells .. " " .. #LP.petCells .. " " .. #LP.partyPets, "40 40 5", "40 cells, 40 pet cells, 5 party pets")
eq(drivers[1] and drivers[1][1], LP.holder, "the visibility driver is on the party-pet holder")
eq(drivers[1] and drivers[1][3], "[group:raid] hide; show", "with the plan's condition")
local pp, cp = { LP.pets:GetPoint(1) }, { LP.partyPets[2]:GetPoint(1) }
check(pp[1] == "TOPLEFT" and pp[2] == LP.grid and pp[3] == "TOPRIGHT" and pp[4] == 6, "pets on the grid's right edge, 6 apart")
check(cp[1] == "TOP" and cp[2] == LP.cells[2] and cp[3] == "BOTTOM" and cp[5] == -6, "partypet1 under the second cell")
check(WoW.unitWatch[LP.partyPets[5]], "party pets are unit-watched")
eq(LP.set, A.ROW, "built with 2 members: the row")
eq(LP.grid:GetAttribute("point"), "LEFT", "the row's point")
eq(LP.grid:GetAttribute("showParty"), true, "and it lists a party")
local gp = { LP.grid:GetPoint(1) }
check(gp[1] == "BOTTOM" and math.abs(gp[5] - (152 + 68)) < 0.01 and gp[4] == 960, "bottom centre at baseline + 68")

-- Precreation (Codex P2 on #70): the client's pass over 40 cells gives child 1
-- the column anchor too, and the one-column pass back keeps it. A header
-- that anchors child 1 as the client does (SecureGroupHeaders.lua:201-205),
-- showing a party of 2 once startingIndex is back to 1.
local function fakeHeader()
    local h = { attrs = { point = "LEFT", columnAnchorPoint = "BOTTOM", unitsPerColumn = 5 }, kids = {} }
    local function anchor(c, p, ...)
        for i = #c._points, 1, -1 do if c._points[i][1] == p then table.remove(c._points, i) end end
        c:SetPoint(p, ...)
    end
    function h:GetAttribute(k) return self.attrs[k] end
    function h:SetAttribute(k, v) self.attrs[k] = v if self.shown then self:layout() end end
    function h:Show() self.shown = true self:layout() end
    function h:layout()
        local start = self.attrs.startingIndex or 1
        local n = start <= 0 and 1 - start or 2
        for i = 1, math.max(n, #self.kids) do
            local c = self.kids[i]
            if not c then
                c = CreateFrame("Button", nil, UIParent)
                self.kids[i], self.attrs["child" .. i] = c, c
            end
            if i > n then
                c:Hide()
                c:ClearAllPoints()
            elseif i == 1 then
                c:Show()
                anchor(c, self.attrs.point, self, self.attrs.point, 0, 0)
                if n > self.attrs.unitsPerColumn then
                    anchor(c, self.attrs.columnAnchorPoint, self, self.attrs.columnAnchorPoint, 0, 0)
                end
            else
                c:Show()
                anchor(c, self.attrs.point, self.kids[i - 1], "RIGHT", 6, 0)
            end
        end
    end
    return h
end
local kids, stale = L.precreate(fakeHeader(), 40)
eq(#kids .. " " .. stale, "40 2", "precreation leaves child 1 with two anchors (logged)")
eq(kids[1]:GetNumPoints(), 1, "cleared and re-laid: child 1 has its point only")
eq(kids[2]:GetNumPoints(), 1, "and child 2 its own")

-- The batch: the complete set (no party key left over), _ignore off after,
-- anchors cleared or kept.
for _, c in ipairs(LP.cells) do c._points = { { "LEFT" } } end
L.applySet(A.COLUMNS, false)
eq(LP.cells[3]:GetNumPoints(), 1, "the swap experiment keeps the anchors")
L.applySet(A.COLUMNS, true)
eq(drivers[#drivers][1] == LP.holder and drivers[#drivers][3], "hide", "the columns re-register the holder's driver as hide")
eq(LP.cells[3]:GetNumPoints(), 0, "the batch clears them")
eq(LP.grid:GetAttribute("_ignore"), nil, "_ignore is off after the batch")
eq(LP.grid:GetAttribute("groupBy"), "GROUP", "the columns group by subgroup")
eq(LP.grid:GetAttribute("yOffset"), -6, "the columns' yOffset")
gp = { LP.grid:GetPoint(1) }
check(math.abs(gp[5] - 152) < 0.01, "the columns' bottom on the baseline")

-- The grid check, on a party of 2 laid out by hand (the stub has no layout).
L.applySet(A.ROW, true)
eq(drivers[#drivers][3], "[group:raid] hide; show", "the row gives it the raid condition back")
eq(LP.grid:GetAttribute("groupBy"), nil, "the row clears groupBy (INDEX order: pets under owners)")
eq(LP.grid:GetAttribute("groupingOrder"), nil, "and groupingOrder")
local function place(f, x, y, w, h) f._center, f._width, f._height = { x, y }, w, h end
place(LP.grid, 960, 220 + 30, 198, 60)
for i, c in ipairs(LP.cells) do c._shown = i <= 2; c._points = i <= 2 and { { "LEFT" } } or {} end
LP.cells[1]._attrs.unit, LP.cells[2]._attrs.unit = "player", "party1"
place(LP.cells[1], 960 - 51, 250, 96, 60)
place(LP.cells[2], 960 + 51, 250, 96, 60)
local ok, why = L.check({ combat = false })()
check(ok, "a party of 2 in one row holds: " .. tostring(why))
place(LP.cells[2], 960 - 51, 250 - 66, 96, 60)
ok, why = L.check({ combat = false })()
check(not ok and why:find("1 columns x 2 rows, want 2 x 1"), "a cell left under the first fails: " .. tostring(why))
place(LP.cells[2], 960 + 51, 250, 96, 60)
place(LP.grid, 960, 250 + 10, 198, 60)
ok, why = L.check({ combat = false })()
check(not ok and why:find("bottom"), "a grid off the baseline fails: " .. tostring(why))
place(LP.grid, 960, 250, 198, 60)
ok, why = L.check({ combat = true })()
check(not ok and why:find("not in combat"), "an in-combat step out of combat fails")
group.sub = 2
ok, why = L.check({ combat = false })()
check(not ok and why:find("2 cells shown, the roster lists 3"), "a missing cell fails: " .. tostring(why))
group.sub = 1
-- Each step's roster (Codex P2 on #70): Next before the change can't pass.
ok, why = L.check({ combat = false, roster = "party" })()
check(ok, "the party step in a party holds: " .. tostring(why))
ok, why = L.check({ combat = false, roster = "raid" })()
check(not ok and why:find("the group is party, the step wants raid"), "a conversion step in an unchanged party fails: "
    .. tostring(why))
group.inGroup = false
ok, why = L.check({ roster = "party" })()
check(why:find("the group is solo, the step wants party"), "a rejoin step still alone fails: " .. tostring(why))
ok, why = L.check({ roster = "solo" })()
check(not why:find("the step wants"), "the solo step alone holds: " .. tostring(why))
group.inGroup = true

-- M2 and M4 on the same hand layout.
place(LP.pets, 960 + 99 + 6 + 32, 280 - 0.05, 64, 0.1)
ok, why = L.check({ combat = false, pets = true })()
check(ok, "pets on the grid's top-right hold: " .. tostring(why))
place(LP.pets, 960 + 99 + 6 + 32, 300, 64, 0.1)
ok = L.check({ combat = false, pets = true })()
check(not ok, "pets left behind fail")
WoW.units.pet = { name = "Wolf" }
LP.partyPets[1]._shown = false
ok, why = L.check({ combat = false, partyPets = true })()
check(not ok and why:find("pet exists but isn't shown"), "a pet not shown in a party fails: " .. tostring(why))
LP.partyPets[1]._shown = true
place(LP.partyPets[1], 960 - 51, 220 - 6 - 15, 96, 30)
ok, why = L.check({ combat = false, partyPets = true })()
check(ok, "the pet under its owner holds: " .. tostring(why))
place(LP.partyPets[1], 960 + 51, 220 - 6 - 15, 96, 30)
ok, why = L.check({ combat = false, partyPets = true })()
check(not ok and why:find("pet isn't under player"), "a pet under the wrong cell fails: " .. tostring(why))
-- Under the columns the holder must be hidden (its driver says hide).
L.applySet(A.COLUMNS, true)
ok, why = L.check({ partyPets = true })()
check(not ok and why:find("holder shown=true"), "a holder shown under the columns fails: " .. tostring(why))
LP.holder._shown = false
ok, why = L.check({ partyPets = true })()
check(not why:find("holder"), "hidden under the columns holds: " .. tostring(why))
LP.holder._shown = true
L.applySet(A.ROW, true)
WoW.units.pet = nil

-- Two rows back to one without the clear (a raid of 6 falling to 5 in combat):
-- passes while the first cell keeps its size, and leaves the set applied.
WoW.SetUnit("party1", { name = "Other", class = "PALADIN", player = true })   -- the header lists two
WoW.layoutHeaders()
for i, c in ipairs(LP.cells) do c._points = i <= 2 and { { "LEFT" } } or {} end
ok, why = L.collapse()
check(ok, "collapse: a first cell that keeps its size holds: " .. tostring(why))
eq(LP.grid:GetAttribute("unitsPerColumn"), 5, "and the row's unitsPerColumn is back")
eq(LP.cells[1]:GetNumPoints(), 0, "and the set re-applied with the clear (no stale anchor left)")
place(LP.cells[1], 960 - 51, 250, 198, 60)
ok, why = L.collapse()
check(not ok and why:find("w=198"), "a stretched first cell fails: " .. tostring(why))
place(LP.cells[1], 960 - 51, 250, 96, 60)
LP.cells[2]._shown = false
ok, why = L.collapse()
check(not ok and why:find("needs two cells"), "collapse needs a party of 2: " .. tostring(why))
LP.cells[2]._shown = true
WoW.units.party1 = nil

-- Out of combat, the set follows the member count; in combat it waits.
-- A raid of 5 or fewer keeps the row (GlassUI#30); 6 get the columns.
WoW.raid = { player = { index = 1, subgroup = 1 } }
L.sync()
eq(LP.set, A.ROW, "a raid of 2: still the row")
group.members = 6
WoW.combat = true
L.sync()
eq(LP.set, A.ROW, "in combat the set waits")
WoW.combat = false
L.sync()
eq(LP.set, A.COLUMNS, "out of combat, 6 members get the columns")
group.members = 2
L.sync()
eq(LP.set, A.ROW, "back to 2: the row")
-- The forced columns (a raid of 6+ the beta can't gather), released after combat.
L.force()
eq(LP.set, A.COLUMNS, "forced: the columns with 2 members")
WoW.combat = true
check(not L.released(), "released only out of combat")
eq(LP.set, A.COLUMNS, "and the columns stay meanwhile")
WoW.combat = false
check(L.released(), "after combat: released")
eq(LP.set, A.ROW, "and the row applies")
eq(LP.force, nil, "the force is gone")
WoW.raid = nil

-- The candidate driver (GlassUI#35): a plain frame behind [@raid1,exists],
-- judged by the frame and by the parse. The driver itself is the client's.
rawset(_G, "SecureCmdOptionParse", function(v)
    if v == A.CANDIDATE then return UnitExists("raid1") and "hide" or "show" end
    return "show"
end)
check(L.buildCandidate(), "the candidate builds out of combat")
eq(drivers[#drivers][1] == LP.candidate and drivers[#drivers][3], "[@raid1,exists] hide; show",
    "its driver is the unit test")
LP.candidate._shown = true
ok, why = L.candidateHolds({ roster = "party", combat = false })()
check(ok, "a party: shown holds: " .. tostring(why))
WoW.raid = { player = { index = 1, subgroup = 1 } }
WoW.units.raid1 = { name = "Me" }
WoW.combat = true
ok, why = L.candidateHolds({ roster = "raid", combat = true })()
check(not ok and why:find("shown=true in a raid=true"), "a raid in combat, still shown, fails: " .. tostring(why))
LP.candidate._shown = false
ok, why = L.candidateHolds({ roster = "raid", combat = true })()
check(ok, "hidden in a raid in combat holds: " .. tostring(why))
ok, why = L.candidateHolds({ roster = "party", combat = true })()
check(not ok and why:find("the step wants party"), "the step's roster is required: " .. tostring(why))
WoW.units.raid1 = nil
ok, why = L.candidateHolds({ roster = "raid" })()
check(not ok and why:find("parses show"), "a parse that disagrees fails: " .. tostring(why))
WoW.raid, WoW.combat = nil, false

-- The shipped layout's check (grid): Glass Raid Frames stood in for by a
-- table with what the check reads (LayoutState, Layout._test.L, Profile).
local GC = L.G
ok, why = L.gridCheck({})()
check(not ok and why:find("not loaded"), "no Glass Raid Frames: the check fails: " .. tostring(why))
local function frame() return CreateFrame("Button", nil, UIParent) end
local fake = { cells = {}, petCells = {}, partyPets = { frame() } }
for i = 1, 3 do fake.cells[i] = frame() end
fake.grid, fake.pets, fake.holder = frame(), frame(), frame()
fake.set = { name = "row" }
fake.headers = { fake.grid }
fake.cellW, fake.cellH = 96, 60
local prof = { showPets = false }
local state = { mode = "hud", l = 960 - 99, b = 220, w = 198, h = 60, top = 280, base = 152 }
local grf = { layoutOn = true, role = "HEALER", Profile = function() return prof end,
    LayoutState = function() return state end,
    Layout = { _test = { L = fake }, GridSize = function(_, n) return n * 96 + (n - 1) * 6, 60 end } }
rawset(_G, "GlassRaidFrames", grf)
place(fake.grid, 960, 250, 198, 60)
fake.cells[1]._attrs.unit, fake.cells[2]._attrs.unit = "player", "party1"
place(fake.cells[1], 960 - 51, 250, 96, 60)
place(fake.cells[2], 960 + 51, 250, 96, 60)
fake.cells[1]._points, fake.cells[2]._points, fake.cells[3]._points = { { "LEFT" } }, { { "LEFT" } }, {}
fake.cells[3]._shown = false
fake.holder._shown = false
group.inGroup, group.sub, group.members = true, 1, 2
ok, why = L.gridCheck({ roster = "party", combat = false })()
check(ok, "a party of 2 on its baseline, centred, as announced: holds: " .. tostring(why))
ok, why = L.gridCheck({ roster = "raid" })()
check(not ok and why:find("the step wants raid"), "the step's roster is required: " .. tostring(why))
-- A party of 2 shown as one cell, laid out and announced for one, fails: the
-- grid is checked against the roster (Codex P2 on #73).
fake.cells[2]._shown = false
place(fake.grid, 960, 250, 96, 60)
place(fake.cells[1], 960, 250, 96, 60)
state.l, state.w = 960 - 48, 96
ok, why = L.gridCheck({ roster = "party", combat = false })()
check(not ok and why:find("1 cells shown, the roster lists 2"), "a member missing from the grid fails: " .. tostring(why))
-- An empty grid announced as width 0, in a party: fails too.
fake.cells[1]._shown = false
state.w = 0
ok, why = L.gridCheck({ roster = "party", combat = false })()
check(not ok and why:find("0 cells shown, the roster lists 2"), "an empty grid in a party fails: " .. tostring(why))
-- Alone: your own cell is expected only when the grid shows you solo.
group.inGroup, group.sub = false, 0
ok, why = L.gridCheck({ roster = "solo" })()
check(not why:find("cells shown"), "alone, show-solo off: an empty grid is right: " .. tostring(why))
fake.grid._attrs.showSolo = true
ok, why = L.gridCheck({ roster = "solo" })()
check(not ok and why:find("0 cells shown, the roster lists 1"), "alone, show-solo on: an empty grid fails: " .. tostring(why))
fake.grid._attrs.showSolo = nil
group.inGroup, group.sub = true, 1
fake.cells[1]._shown, fake.cells[2]._shown = true, true
place(fake.grid, 960, 250, 198, 60)
place(fake.cells[1], 960 - 51, 250, 96, 60)
state.l, state.w = 960 - 99, 198
state.top = 300
ok, why = L.gridCheck({ combat = false })()
check(not ok and why:find("state top"), "a grid that isn't where it's announced fails: " .. tostring(why))
state.top = 280
place(fake.grid, 960, 250, 198, 70)
ok, why = L.gridCheck({ combat = false })()
check(not ok and why:find("formula"), "a grid of another size than the client's formula fails: " .. tostring(why))
place(fake.grid, 960, 250, 198, 60)
-- In combat: compared with where combat began, not with the state.
WoW.combat = true
L.gridEv._scripts.OnEvent(L.gridEv, "PLAYER_REGEN_DISABLED")
state.top = 999
ok, why = L.gridCheck({ combat = true, held = true })()
check(ok, "in combat, held where it began: holds (the state isn't refreshed in combat): " .. tostring(why))
place(fake.grid, 960, 260, 198, 60)
ok, why = L.gridCheck({ combat = true, held = true })()
check(not ok and why:find("bottom moved"), "a grid whose bottom moved in combat fails: " .. tostring(why))
place(fake.grid, 960, 250, 198, 60)
GC.inCombat = 1
ok, why = L.gridCheck({ combat = true })()
check(not ok and why:find("in combat"), "an announcement in combat fails: " .. tostring(why))
GC.inCombat = 0
WoW.combat = false
state.top = 280
ok, why = L.gridCheck({ after = true })()
check(not ok and why:find("nothing announced after combat"), "nothing announced after combat fails: " .. tostring(why))
GC.announced = GC.atCombat + 1
ok = L.gridCheck({ after = true })()
check(ok, "announced after combat: holds")
-- Pets: the column reserved in a raid's announced width.
prof.showPets = true
WoW.raid = { player = { index = 1, subgroup = 1 } }
fake.set = { name = "row" }
ok, why = L.gridCheck({ pets = true })()
check(not ok and why:find("reserved"), "a raid's pet column not in the announced width fails: " .. tostring(why))
state.w, state.l = 198 + 70, 960 - 134
ok, why = L.gridCheck({ pets = true })()
check(ok, "reserved: holds: " .. tostring(why))
WoW.raid = nil
-- A blocked action on Glass Raid Frames fails every later check.
L.gridEv._scripts.OnEvent(L.gridEv, "ADDON_ACTION_BLOCKED", "GlassRaidFrames", "Frame:Show()")
L.gridEv._scripts.OnEvent(L.gridEv, "ADDON_ACTION_BLOCKED", "OtherAddon", "OtherFrame:Hide()")
ok, why = L.gridCheck({})()
check(not ok and why:find("blocked: ADDON_ACTION_BLOCKED Frame:Show") and not why:find("Other"),
    "an action blocked on Glass Raid Frames fails (others' don't count): " .. tostring(why))
GC.blocked = {}
-- A column is a raid group (#110): what each header shows, against the raid
-- API, and where.
fake.headers, fake.set, fake.cells = {}, { name = "columns" }, {}
grf.Layout.GAP = 6
WoW.raid = {}
local at = {}
for i, sub in ipairs({ 1, 1, 2, 3, 3, 3 }) do WoW.raid["raid" .. i] = { index = i, subgroup = sub } end
for k = 1, 3 do
    local h = frame()
    for i = 1, 5 do
        local c = frame()
        c._shown = false
        h._attrs["child" .. i] = c
        fake.cells[#fake.cells + 1] = c
    end
    fake.headers[k] = h
end
local function cell(k, i, unit, x, y)
    local c = fake.headers[k]._attrs["child" .. i]
    c._shown, c._attrs.unit = true, unit
    place(c, x, y, 96, 60)
    at[unit] = c
end
cell(1, 1, "raid1", 500, 400); cell(1, 2, "raid2", 500, 334)
cell(2, 1, "raid3", 602, 400)
cell(3, 1, "raid4", 704, 400); cell(3, 2, "raid5", 704, 334); cell(3, 3, "raid6", 704, 268)
group.inGroup, group.members = true, 6
ok, why = L.groupsCheck({ combat = false })()
check(ok, "each group in its own column: holds: " .. tostring(why))
at.raid3._attrs.unit, at.raid4._attrs.unit = "raid4", "raid3"
ok, why = L.groupsCheck({ combat = false })()
check(not ok and why:find("raid4 is shown in column 2, not its group"), "a member in another group's column fails: " .. tostring(why))
at.raid3._attrs.unit, at.raid4._attrs.unit = "raid3", "raid4"
at.raid6._shown = false
ok, why = L.groupsCheck({ combat = false })()
check(not ok and why:find("raid6 of group 3 isn't shown"), "a member missing fails: " .. tostring(why))
at.raid6._shown = true
place(at.raid3, 560, 400, 96, 60)
ok, why = L.groupsCheck({})()
check(not ok and why:find("overlaps"), "two tiles over each other fail: " .. tostring(why))
place(at.raid3, 602, 400, 96, 60)
-- In combat: a group that was empty must have gained someone, on screen and
-- clear of the raid pets.
WoW.combat = true
L.gridEv._scripts.OnEvent(L.gridEv, "PLAYER_REGEN_DISABLED")
ok, why = L.groupsCheck({ combat = true, joined = true })()
check(not ok and why:find("no group that was empty"), "the roster untouched in combat fails: " .. tostring(why))
WoW.raid.raid3.subgroup = 1
at.raid3._shown = false
cell(1, 3, "raid3", 500, 268)
ok, why = L.groupsCheck({ combat = true, joined = true })()
check(not ok and why:find("no group that was empty"), "a move to a group in use isn't enough: " .. tostring(why))
at.raid3._shown = false
WoW.raid.raid3.subgroup = 4
fake.headers[4] = frame()
fake.headers[4]._attrs.child1 = frame()
cell(4, 1, "raid3", 880, 400)
ok, why = L.groupsCheck({ combat = true, joined = true })()
check(ok, "someone in a group that was empty: holds: " .. tostring(why))
place(at.raid3, UIParent:GetWidth() + 10, 400, 96, 60)
ok, why = L.groupsCheck({ combat = true, joined = true })()
check(not ok and why:find("raid3 is off screen"), "a new tile off screen fails: " .. tostring(why))
place(at.raid3, 880, 400, 96, 60)
fake.petCells = { frame() }
fake.petCells[1]._attrs.unit = "raidpet1"
place(fake.petCells[1], 880, 400, 64, 28)
ok, why = L.groupsCheck({ combat = true, joined = true })()
check(not ok and why:find("raid3 overlaps raidpet1"), "a new tile over a raid pet fails: " .. tostring(why))
fake.petCells = {}
WoW.combat = false
WoW.raid = nil
ok, why = L.groupsCheck({})()
check(not ok and why:find("not in a raid"), "it needs a raid: " .. tostring(why))
-- The legacy grid after /grf layout off.
grf.layoutOn = false
state.mode = "legacy"
ok = L.legacyCheck()
check(not ok, "layout off without the eight headers: not the legacy grid")
rawset(_G, "GlassRaidFramesGroup8", frame())
ok, why = L.legacyCheck()
check(ok, "layout off, eight headers, announced as legacy: holds: " .. tostring(why))
-- The glide procedure's steps drive Glass Raid Frames' own settings.
local previewing, modes, mode = nil, {}, "hud"
grf.Settings = {
    Preview = function(n) previewing = n; return true end,
    SetLayoutMode = function(m) modes[#modes + 1] = m; mode = m; return true end,
}
grf.Layout.Previewing = function() return previewing end
grf.Layout.ModeOf = function() return mode end
check(L.previewAt(40)(), "a preview of 40 holds when it shows")
eq(previewing, 40, "asked for 40")
grf.Settings.Preview = function() return false, "not in combat" end
check(not L.previewAt(10)(), "a refused preview fails")
grf.Settings.Preview = function(n) previewing = n; return true end
check(L.previewAt(nil)() and previewing == nil, "ending it holds when it ended")
L.switchMode("side")()
L.switchMode(nil)()
eq(table.concat(modes, ","), "side,hud", "the mode goes to the side and back to what it was")
GC.blocked, GC.inCombat = {}, 0
check(L.cleanRun(), "a run with nothing blocked is clean")
GC.inCombat = 1
check(not L.cleanRun(), "an announcement in combat isn't")
GC.inCombat = 0
rawset(_G, "GlassRaidFrames", nil)
rawset(_G, "GlassRaidFramesGroup8", nil)
check(#WoW.chat == 0, "the layout probe wrote nothing to chat")

--------------------------------------------------------------------------------
-- The audit's procedures (Audit.lua, #78, FOREVER-PROBE section 18): the
-- checks that decide each step, on a fake Glass Raid Frames.
--------------------------------------------------------------------------------
local AU = ns._test.audit
if not rawget(_G, "GetBindingAction") then rawset(_G, "GetBindingAction", function() return nil end) end

-- 18.1: the lockdown's order. The client's order passes; the opposite fails;
-- too few fights is "not yet".
-- The audit's own event frame, driven directly (RaidProbe's manual tiles
-- above would paint on a real regen event).
local function regen(event, locked)
    WoW.combat = locked
    AU.regenEv._scripts.OnEvent(AU.regenEv, event)
    WoW.combat = false
end
AU.regenReset()
regen("PLAYER_REGEN_DISABLED", true); regen("PLAYER_REGEN_ENABLED", false)
local okR, whyR = AU.regenCheck(1)()
check(okR, "lockdown on inside DISABLED and off inside ENABLED: holds (" .. tostring(whyR) .. ")")
okR, whyR = AU.regenCheck(3)()
check(not okR and whyR:find("fights seen: 1 of 3"), "one fight of three asked: not yet")
AU.regenReset()
regen("PLAYER_REGEN_DISABLED", false); regen("PLAYER_REGEN_ENABLED", true)   -- the other order
okR, whyR = AU.regenCheck(1)()
check(not okR and whyR:find("off=1") and whyR:find("on=1"), "the other order fails: " .. tostring(whyR))
check(consoleHas("regen: PLAYER_REGEN_DISABLED with InCombatLockdown%(%)=false"), "each event logs the lockdown it saw")

-- A fake Glass Raid Frames with one dressed cell.
local cell = CreateFrame("Button", "AuditCell", UIParent, "SecureUnitButtonTemplate")
cell.body = CreateFrame("Frame", nil, cell)
cell.hoverRim = cell.body:CreateTexture(); cell.hoverRim._alpha = 0
cell.nameText = cell.body:CreateFontString()
cell.grfInd = { byKey = { debuffs = { c = CreateFrame("Frame", nil, cell.body) } } }
cell._attrs.unit = "party1"; cell.unit = "party1"
local prof = {}
local fakeL = {}
local grf = {
    Header = { container = {}, children = { cell }, AllChildren = function() return { cell } end },
    paintFailures = {}, blockedTotal = 0, layoutOn = true, role = "HEALER",
    Profile = function() return prof end,
    Layout = { ModeOf = function() return "hud" end, _test = { L = fakeL } },
    LayoutState = function() return { l = 1, b = 2, base = 3, mode = "hud" } end,
    ClickCast = { _test = { keyButtons = { ["1"] = CreateFrame("Button", "GlassRaidFramesKey1", UIParent) } } },
    Settings = { SetRole = function(r) grf.role = r:upper(); return true end },
    Frames = { SetName = function(fs, first, surname) fs:SetFormattedText("%s%s%s", first, " ", surname) end },
}
rawset(_G, "GlassRaidFrames", grf)

-- 18.2: the body unprotected passes; protected fails.
check(AU.protectedReport(), "the protected report reads the frames")
check(AU.bodyCheck(), "an unprotected body holds")
cell.body._protected = true
AU.protectedReport()
check(not AU.bodyCheck(), "a protected body fails")
cell.body._protected = nil
check(consoleHas("protected: its body %-> "), "each frame's answer is logged")

-- 18.3: identity. Plain names: no failure; a secret name is counted; a
-- recorded name-painter failure fails.
WoW.SetUnit("party1", { name = "Karuzo Elegia", class = "PRIEST", player = true })
local okI, whyI, names = AU.identityReport()
check(okI and names == "secret names=0", "plain names: holds (" .. tostring(names) .. ")")
WoW.secretFields.name = true
okI, whyI, names = AU.identityReport()
check(okI and names == "secret names=2", "secret names are counted, GetUnitName's throw logged: " .. tostring(names))
check(consoleHas("GetUnitName=THREW"), "Blizzard's GetUnitName threw on the secret surname")
check(consoleHas("SetName%(first, surname%) for %w+=ok"), "both secret returns joined by the client on a probe text")
grf.Frames.SetName = function() error("no secrets here") end
local okJ, _, _, joined = AU.identityReport()
check(not okJ and joined:find("^joined=THREW .*no secrets here"), "a throwing join fails the step: " .. tostring(joined))
grf.Frames.SetName = function(fs, first, surname) fs:SetFormattedText("%s%s%s", first, " ", surname) end
-- The probe measures GetUnitName throwing on a secret surname, under pcall:
-- the two reports above, one throw each, swallowed on purpose (the kit's
-- done() fails on a swallowed secret touch otherwise).
eq(WoW.secretBlocked, 2, "the probe's GetUnitName reads were the only secret touches it swallowed")
WoW.secretBlocked, WoW.secretBlockedFirst = 0, nil
WoW.secretFields.name = nil
grf.paintFailures["painter name"] = "boom"
check(not AU.identityReport(), "a 'painter name' failure fails")
grf.paintFailures["painter name"] = nil

-- 18.4: reflows. Unit changes split into same/new token, aura rebinds counted.
-- Since #119 the tile counts its real rebinds (grfInd.rebinds): a call for
-- the same token and person rebinds nothing.
cell.grfInd = { rebinds = 0 }
cell.onUnitChanged = function(self, unit)
    if unit ~= self.boundTo then self.boundTo = unit; self.grfInd.rebinds = self.grfInd.rebinds + 1 end
end
AU.toggleReflows()
check(AU.reflows() ~= nil, "/fp raid reflows switches the counter on")
cell._scripts.OnAttributeChanged(cell, "unit", "party1")
cell._scripts.OnAttributeChanged(cell, "unit", "party2")
cell:onUnitChanged("party2")
cell:onUnitChanged("party2")
AU.reflowEv._scripts.OnEvent(AU.reflowEv, "GROUP_ROSTER_UPDATE"); WoW.flushTimers()   -- the audit's frame alone
local R = AU.reflows()
eq(R.changes .. "/" .. R.same .. "/" .. R.changed .. "/" .. R.rebinds .. "/" .. R.calls .. "/" .. R.rosters, "2/1/1/1/2/1",
    "two unit changes (one same token), one real rebind of two calls, one roster update")
check(consoleHas("reflows: roster updates=1 unit changes=2 %(same token=1, new token=1%) aura rebinds=1 %(of 2 calls%)"),
    "logged after the roster update")
cell.grfInd = nil
AU.toggleReflows()
check(AU.reflows() == nil, "and off again")

-- 18.5: a hidden tile. Rim out and no tooltip owned passes; a lit rim fails;
-- each check consumes the hides it saw, so the next needs a fresh one; a
-- hide in combat passes only the combat step (Codex on #81).
check(AU.hoverHooks(), "the hover hooks go on")
cell._scripts.OnEnter(cell, true)
cell._scripts.OnHide(cell)
local okH, rimH = AU.hiddenTileState(false)()
check(okH and rimH == "rim=0", "a hidden tile with its rim out holds (" .. tostring(rimH) .. ")")
check(not AU.hiddenTileState(false)(), "the same hide can't pass a second check")
cell._scripts.OnHide(cell)
cell.hoverRim._alpha = 1
check(not AU.hiddenTileState(false)(), "a lit rim on a hidden tile fails")
cell.hoverRim._alpha = 0
WoW.combat = true; cell._scripts.OnHide(cell); WoW.combat = false
check(not AU.hiddenTileState(false)(), "a hide in combat isn't the out-of-combat step's")
cell._scripts.OnHide(cell)
check(not AU.hiddenTileState(true)(), "nor an out-of-combat hide the combat step's")
WoW.combat = true; cell._scripts.OnHide(cell); WoW.combat = false
check(AU.hiddenTileState(true)(), "a hide in combat passes the combat step")
check(consoleHas("hidden tile=\"AuditCell\" in combat=true") or consoleHas("hidden tile=AuditCell in combat=true"),
    "the hide's combat state is logged")
check(not AU.otherTooltipState(), "no tooltip up: the other-tooltip check fails")
local tooltip0 = rawget(_G, "GameTooltip")
rawset(_G, "GameTooltip", { IsShown = function() return true end, GetOwner = function() return nil end })
cell._scripts.OnHide(cell)
check(AU.otherTooltipState(), "another frame's tooltip up after a tile hid: holds")
check(not AU.otherTooltipState(), "without a fresh hide: fails")
rawset(_G, "GameTooltip", tooltip0)

-- 18.6: an interrupted drag. The save must change, nothing blocked, no live drag.
AU.dragSetup()
local okD, whyD = AU.dragCheck("layout")()
check(not okD and whyD:find("none %-> none"), "nothing saved: fails")
prof.layoutPos = { hud = { x = 10, y = 20 } }
okD, whyD = AU.dragCheck("layout")()
check(okD and whyD:find("%-> 10,20"), "a new save holds: " .. tostring(whyD))
grf.blockedTotal = 1
check(not AU.dragCheck("layout")(), "a blocked action fails it")
grf.blockedTotal = 0
fakeL.live = { 1, 2 }
check(not AU.dragCheck("layout")(), "a lingering live drag fails it")
fakeL.live = nil
check(AU.placedCheck(), "placed out of combat: holds")
WoW.combat = true
check(not AU.placedCheck(), "still in combat: not yet")
WoW.combat = false

-- 18.7: the key-list change is one row more for this role, frames only; the
-- live keys are those bound to our key buttons; the hover steps complete by
-- themselves (Codex on #81: a role switch changed the mode and the rows).
local rows = { { key = "1", spell = 2061 } }
local anywhere = true
grf.ClickCast.Rows = function() return rows end
grf.ClickCast.Anywhere = function() return anywhere end
grf.ClickCast.Set = function(bind, isMouse, spell, pinned)
    local r = { key = bind, spell = spell, pinned = pinned }; rows[#rows + 1] = r; return r
end
grf.ClickCast.Remove = function(row) for i, r in ipairs(rows) do if r == row then table.remove(rows, i) end end end
local liveB = {}
local gba = rawget(_G, "GetBindingAction")
rawset(_G, "GetBindingAction", function(key) return liveB[key] end)
eq((AU.liveKeys("test")), 0, "no binding: none live")
liveB["1"] = "CLICK GlassRaidFramesKey1:LeftButton"
local live, n = AU.liveKeys("test")
eq(live .. "/" .. n, "1/1", "a binding that clicks our key button is live")
check(consoleHas("stillcursor: test: live bindings 1 of 1"), "logged")
check(not AU.stillSetup(), "keys anywhere: the setup refuses")
anywhere = false
rows[2] = { key = "CTRL-F10", spell = 2061, raidProbe = true }   -- an abandoned run's
rows[3] = { key = "CTRL-F10", spell = 139 }                      -- the owner's own (Codex on #81)
check(AU.stillSetup(), "frames only with a spell key row: set up")
eq(#rows, 2, "the leftover probe row is removed first")
eq(rows[2].key .. "/" .. rows[2].spell, "CTRL-F10/139", "the owner's CTRL-F10 row survives")
rows[3] = { key = "CTRL-F9", spell = 139 }
rows[4] = { key = "CTRL-F8", spell = 139 }
check(not AU.stillSetup(), "every probe key bound by the owner: the setup refuses")
eq(#rows, 4, "and removes nothing")
rows[3], rows[4] = nil, nil
check(AU.stillSetup(), "CTRL-F10 taken: set up on the next key")
local okW, whyW = AU.hoveredWithKeys()
check(not okW, "no tile under the cursor: waiting (" .. tostring(whyW) .. ")")
cell._scripts.OnEnter(cell, true)
check(AU.hoveredWithKeys(), "hovered with a live key: completes")
check(not AU.keysChange(), "the change: one row more, read on the next poll")
eq(#rows, 3, "the probe row is saved")
eq(rows[3].key .. "/" .. rows[3].spell .. "/" .. tostring(rows[3].raidProbe), "CTRL-F9/2061/true",
    "under the free probe key, with the model's spell, flagged as the probe's")
check(AU.keysChange(), "the next poll reads the keys and completes")
check(consoleHas("after one key row more, the cursor still: live bindings 1 of 1"), "the keys after the change are logged")
local okE, whyE = AU.reEntered()
check(not okE and whyE == "move off the tile and back on", "not re-entered yet")
cell._scripts.OnLeave(cell, true); cell._scripts.OnEnter(cell, true)
check(AU.reEntered(), "re-entered with the key live: completes")
check(AU.restoreRows(), "the probe row goes")
eq(#rows, 2, "the saved rows are as before")
eq(rows[2].key .. "/" .. rows[2].spell, "CTRL-F10/139", "the owner's row still there")
rows[2] = nil
check(not AU.reflowed(), "no roster change yet")
AU.reflowEv._scripts.OnEvent(AU.reflowEv, "GROUP_ROSTER_UPDATE")
check(not AU.reflowed(), "a roster change: seen, read on the next poll")
check(AU.reflowed(), "then completes")
check(consoleHas("after a reflow under the cursor: live bindings 1 of 1"), "the keys after the reflow are logged")
rawset(_G, "GetBindingAction", gba)

-- 18.8: the harness's assumptions, exercised in combat: the override calls
-- reach the client (the stub refuses them insecurely in combat).
check(AU.assumptionsSetup(), "the probe's own frames are made")
WoW.combat = true
check(AU.assumptionsRun(), "the combat run completes")
check(consoleHas("assumptions %(combat=true%): IsMovable"), "the effects are logged, in combat")
check(consoleHas("CTRL%-F11 live binding after the protected owner") and consoleHas("CTRL%-F12 live binding after the plain owner"),
    "both override owners were tried (this file's own binding stubs stand in for the client's)")
WoW.combat = false
check(AU.assumptionsRun(), "and the baseline out of combat")

rawset(_G, "GlassRaidFrames", nil)
check(#WoW.chat == 0, "the audit probe wrote nothing to chat")

--------------------------------------------------------------------------------
-- A raid night on its own (Night.lua): the checks run by themselves on the
-- raid's events, once per roster that moved anyone, and record a summary.
--------------------------------------------------------------------------------
local NI = ns._night
check(NI ~= nil, "Night.lua joins RaidProbe")
local runs = {}
L.groupsCheck = function(opts)
    return function()
        runs[#runs + 1] = opts
        if opts.joined then return false, "raid9 is off screen" end
        return true, "fine"
    end
end
L.G.groupsBefore = { [1] = true, [2] = true, [3] = true }
local readyTile = frame()
readyTile:SetAttribute("unit", "raid2")
readyTile.readyIcon = frame()
local tileAtlas = "UI-LFG-ReadyMark-Raid"
readyTile.readyIcon.GetAtlas = function() return tileAtlas end
local secretTile = frame()   -- raid3, whose answer is secret: blank, but for one check
secretTile:SetAttribute("unit", "raid3")
secretTile.readyIcon = frame()
secretTile.readyIcon.GetAtlas = function() return "UI-LFG-ReadyMark-Raid" end
secretTile.readyIcon:Hide()
rawset(_G, "GlassRaidFrames", { layoutOn = true, blocked = { ["Frame:Show()"] = 2 }, paintFailures = {},
    Header = { AllChildren = function() return { readyTile, secretTile } end } })
WoW.raid = {}
for i, sub in ipairs({ 1, 1, 1, 2, 2, 2 }) do
    WoW.raid["raid" .. i] = { index = i, subgroup = sub }
    WoW.SetUnit("raid" .. i, { name = "Member" .. i, class = "PRIEST" })
end
group.inGroup, group.members = true, 6
-- Your own casts aren't logged in a real raid (they buried the night's lines).
local savedCasts = T.P.worldCasts
T.P.worldCasts = nil
WoW.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "guid-r", 99999)
check(not consoleHas("cast succeeded: spell=99999"), "a cast in a raid of 6 isn't logged")
T.P.worldCasts = {}
WoW.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "guid-r", 99998)
check(consoleHas("cast succeeded: spell=99998"), "unless a key procedure is collecting casts")
T.P.worldCasts = savedCasts
local function roster() NI.ev._scripts.OnEvent(NI.ev, "GROUP_ROSTER_UPDATE"); WoW.flushTimers() end
roster()
eq(#runs, 1, "a raid of 6 out of combat: the columns are checked")
check(runs[1].combat == false and not runs[1].joined, "out of combat, without the join")
check(consoleHas("night: columns: PASS %(6 members, groups 1,1,1,2,2,2"), "the result is logged with the groups")
roster()
eq(#runs, 1, "a roster update that moved nobody: not again")
WoW.raid.raid6.subgroup = 3
roster()
eq(#runs, 2, "someone moved: checked again")
-- In combat: a group that was empty at the start gains someone.
WoW.combat = true
NI.ev._scripts.OnEvent(NI.ev, "PLAYER_REGEN_DISABLED")
roster()
eq(#runs, 2, "in combat, nobody in a new group: nothing")
WoW.raid.raid5.subgroup = 8
roster()
eq(#runs, 3, "group 8 filled in combat: checked")
check(runs[3].joined and runs[3].combat, "as a join in combat")
check(consoleHas("night: joined in combat: group 8: FAIL: raid9 is off screen"), "the failure is logged")
roster()
eq(#runs, 3, "the same group isn't checked twice in a fight")
WoW.combat = false
NI.ev._scripts.OnEvent(NI.ev, "PLAYER_REGEN_ENABLED"); WoW.flushTimers()
eq(#runs, 4, "after the fight the columns are checked again")
check(consoleHas("night: after the fight: fps .-, blocked %[Frame:Show%(%)=2%]"), "with what Glass Raid Frames recorded")
-- An ordinary fight: nobody moved, and the columns are still checked after it (Codex on #120).
WoW.combat = true
NI.ev._scripts.OnEvent(NI.ev, "PLAYER_REGEN_DISABLED")
WoW.combat = false
NI.ev._scripts.OnEvent(NI.ev, "PLAYER_REGEN_ENABLED"); WoW.flushTimers()
eq(#runs, 5, "after a fight with the same roster too")
check(runs[5].combat == false and not runs[5].joined, "the out-of-combat check")
-- Ready checks: each player's answer against the icon on their own tile.
local function readyEv(e) NI.ev._scripts.OnEvent(NI.ev, e) end
local function lastLine(prefix)
    local found
    for _, l in ipairs(RaidProbeDB.log) do if l:find(prefix, 1, true) then found = l end end
    return found or ""
end
WoW.SetUnit("raid3", { name = "Member3", class = "PRIEST", readyCheck = WoW.Secret("raid3.readyCheck") })
WoW.SetUnit("raid2", { name = "Member2", class = "PRIEST", readyCheck = "ready" })
NI.readyReport("started")
check(consoleHas("night: ready started: instance=.- units=6 | answers .-ready=1"), "the answers are counted")
check(consoleHas("tile icons shown=1 %(UI%-LFG%-ReadyMark%-Raid=1%) | per tile: all match"),
    "and each tile matches its player's answer")
tileAtlas = "UI-LFG-DeclineMark-Raid"
NI.readyReport("started")
check(consoleHas("per tile: 1 wrong: raid2 UI%-LFG%-DeclineMark%-Raid not UI%-LFG%-ReadyMark%-Raid"),
    "a wrong icon on a tile is caught, though the counts alone would agree")
tileAtlas = "UI-LFG-ReadyMark-Raid"
secretTile.readyIcon:Show()
NI.readyReport("started")
check(consoleHas("per tile: 1 wrong: raid3 UI%-LFG%-ReadyMark%-Raid not nil"),
    "a secret answer during the check: an icon on its tile is wrong (Codex on #120)")
secretTile.readyIcon:Hide()
NI.readyReport("started")
check(lastLine("ready started"):find("per tile: all match", 1, true), "and a blank tile is right")
-- A round from the events: who hadn't answered at the end gets a cross.
WoW.SetUnit("raid2", { name = "Member2", class = "PRIEST", readyCheck = "waiting" })
tileAtlas = "UI-LFG-PendingMark-Raid"
readyEv("READY_CHECK"); WoW.flushTimers()
check(lastLine("ready started"):find("per tile: all match", 1, true), "waiting: the \"?\" matches")
readyEv("READY_CHECK_CONFIRM")
WoW.SetUnit("raid2", { name = "Member2", class = "PRIEST" })   -- the check ends before the sample
WoW.flushTimers()
check(lastLine("ready answer"):find("(at the event: nil=4 waiting=1)", 1, true),
    "the answers read in the event itself are logged beside the later sample")
readyEv("READY_CHECK_FINISHED")
tileAtlas = "UI-LFG-DeclineMark-Raid"
WoW.flushTimers(1)
check(lastLine("ready finished"):find("per tile: all match", 1, true), "at the end the \"?\" became a cross: right")
readyEv("READY_CHECK")   -- a new check within the 11 s
WoW.flushTimers()
check(consoleHas("night: ready 11 s after the end %(no icon expected%): skipped, a new check started"),
    "the old round's cleanup sample doesn't count the new round's icons")
WoW.SetUnit("raid2", { name = "Member2", class = "PRIEST", readyCheck = "waiting" })
readyEv("READY_CHECK_CONFIRM")
WoW.SetUnit("raid2", { name = "Member2", class = "PRIEST" })
readyEv("READY_CHECK_FINISHED")
tileAtlas = "UI-LFG-PendingMark-Raid"
WoW.flushTimers(1)
check(lastLine("ready finished"):find("per tile: 1 wrong: raid2 UI-LFG-PendingMark-Raid not UI-LFG-DeclineMark-Raid", 1, true),
    "a \"?\" left at the end is caught")
readyTile.readyIcon:Hide()
WoW.flushTimers()
check(lastLine("ready 11 s after"):find("shown=0 (none) | per tile: all match", 1, true), "and gone after")
readyTile.readyIcon:Show()
-- A finish a new check overtakes before its sample: the tiles show the new
-- check, so only what the event read is kept, with the client's flag (Codex on #120).
readyEv("READY_CHECK"); WoW.flushTimers()
NI.ev._scripts.OnEvent(NI.ev, "READY_CHECK_FINISHED", true)
readyEv("READY_CHECK")
WoW.flushTimers(1)
local overtaken = lastLine("ready finished")
check(overtaken:find("ready finished: a new check started before the sample | at the event: ", 1, true)
    and overtaken:find("preempted=true", 1, true) and not overtaken:find("per tile", 1, true),
    "a finish overtaken by a new check keeps its event-time answers, not the new tiles")
local savedNow = RaidProbeDB.night[RaidProbeDB.sessions].ready
check(savedNow[#savedNow - 1] == overtaken:match("ready finished: .*$") and savedNow[#savedNow]:find("^ready started"),
    "and saves them, before the new check's start")
WoW.flushTimers()
readyEv("READY_CHECK"); readyEv("READY_CHECK")
WoW.flushTimers()
check(consoleHas("night: ready started: skipped, a new check started"), "a start overtaken before its sample is skipped")
-- The saved lines: answers fold into one, the end has room, and a full list is counted.
local savedReady = RaidProbeDB.night[RaidProbeDB.sessions].ready
local before = #savedReady
for _ = 1, 40 do NI.readyReport("answer") end
eq(#savedReady, before, "answers don't fill the saved lines")
NI.readyReport("finished")
check(#savedReady == before + 2 and savedReady[before + 1]:find("^ready answer") and savedReady[before + 2]:find("^ready finished"),
    "the end is saved, after the last answer")
while #savedReady < NI.MAX_READY - 2 do savedReady[#savedReady + 1] = "filler" end
NI.readyReport("answer")
NI.readyReport("finished")
NI.readyReport("11 s after the end (no icon expected)", { none = true })
check(savedReady[NI.MAX_READY - 2] == "filler" and savedReady[NI.MAX_READY - 1]:find("^ready finished")
    and savedReady[NI.MAX_READY]:find("^ready 11 s after"),
    "two slots left: the end and its cleanup take them, not the answer before (Codex on #120)")
NI.readyReport("finished")
eq(RaidProbeDB.night[RaidProbeDB.sessions].readyDropped, 2, "once full, what's left out is counted")
-- The summary, saved per session.
NI.finish()
local night = RaidProbeDB.night[RaidProbeDB.sessions]
eq(night.columns.runs .. "/" .. night.columns.pass, "4/4", "the column checks are summed up")
eq(night.joins.fails[1], "raid9 is off screen", "and the failed join, with its reason")
eq(#night.ready, NI.MAX_READY, "the ready check lines are kept")
eq(night.blocked[1], "Frame:Show()=2", "and the blocked actions")
rprobe("night")
check(consoleHas("night: on: columns 4/4 passed, joined in combat 0/1, ready check lines " .. NI.MAX_READY
    .. " %(2 not saved: full%)"), "/fp raid night sums it up")
rprobe("night off")
roster()
WoW.raid.raid4.subgroup = 4
roster()
eq(#runs, 5, "off: nothing more this session")
WoW.raid = nil
group.inGroup, group.members = false, 0
rawset(_G, "GlassRaidFrames", nil)
check(#WoW.chat == 0, "the raid night wrote nothing to chat")

done("test_probe")
