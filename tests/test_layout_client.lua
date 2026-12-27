-- The group layout (#69) on Blizzard's own header code: Forever's
-- SecureGroupHeaders.lua lays the cells out and sizes the headers, and the
-- layout's model (what it announces) must agree with it, for every roster.
-- It needs the wow-ui-source checkout ($env:WOW_UI_SOURCE, else
-- ..\wow-ui-source); CI has none and sets WOW_UI_SOURCE_OPTIONAL=1.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local root = os.getenv("WOW_UI_SOURCE") or "../wow-ui-source"
local file = root .. "/Interface/AddOns/Blizzard_RestrictedAddOnEnvironment/SecureGroupHeaders.lua"
if not WoW.useClientHeaders(file) then
    if os.getenv("WOW_UI_SOURCE_OPTIONAL") == "1" then
        io.write("test_layout_client: SKIPPED (no wow-ui-source checkout)\n")
        return
    end
    check(false, "the client's header code isn't at " .. file .. " (set WOW_UI_SOURCE)")
    done("test_layout_client")
end

UIParent._width, UIParent._height = 1920, 1080
GlassRaidFramesCharDB = { role = "HEALER" }
WoW.SetUnit("player", { name = "Karuzo Elegia", class = "PRIEST", player = true })
local GRF = loadAddon({ layout = true, db = { showSolo = true } })
local Lay = GRF.Layout
local L = Lay._test.L

local function roster()
    WoW.layoutHeaders()
    WoW.fire("GROUP_ROSTER_UPDATE")
    WoW.flushTimers()
end

-- What the header shows, by its own code.
local function shown(list)
    local units = {}
    for _, c in ipairs(list) do
        if c._shown and c:GetAttribute("unit") then units[#units + 1] = c:GetAttribute("unit") end
    end
    return #units, units
end

-- Every shown cell anchored only by the applied set's points, at most two.
local function anchorsOk()
    for i, c in ipairs(L.cells) do
        if c._shown then
            if #c._points > 2 then return false, "cell " .. i .. " has " .. #c._points .. " anchors" end
            for _, p in ipairs(c._points) do
                if p[1] ~= L.set.point and p[1] ~= L.set.columnAnchorPoint then
                    return false, "cell " .. i .. " keeps a " .. p[1] .. " anchor under the " .. L.set.name
                end
            end
        end
    end
    return true
end

-- Where a frame's anchors put it, from UIParent's bottom-left: left, bottom,
-- right, top. With several columns child 1 has two (TOP, then LEFT): an edge
-- wins over a middle, as on the old grid of several columns in game.
local FX = { TOPLEFT = 0, LEFT = 0, BOTTOMLEFT = 0, TOP = 0.5, CENTER = 0.5, BOTTOM = 0.5, TOPRIGHT = 1, RIGHT = 1,
    BOTTOMRIGHT = 1 }
local FY = { BOTTOMLEFT = 0, BOTTOM = 0, BOTTOMRIGHT = 0, LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5, TOPLEFT = 1, TOP = 1,
    TOPRIGHT = 1 }
local function screen(f, depth)
    if f == UIParent then return 0, 0, f._width, f._height end
    assert((depth or 0) < 60, "an anchor loop")
    local left, bottom, edgeX, edgeY
    for i = 1, f:GetNumPoints() do
        local p, rel, rp, x, y = f:GetPoint(i)
        local l, b, r, t = screen(rel, (depth or 0) + 1)
        if not left or (FX[p] ~= 0.5 and not edgeX) then
            left, edgeX = l + (r - l) * FX[rp] + (x or 0) - f._width * FX[p], FX[p] ~= 0.5
        end
        if not bottom or (FY[p] ~= 0.5 and not edgeY) then
            bottom, edgeY = b + (t - b) * FY[rp] + (y or 0) - f._height * FY[p], FY[p] ~= 0.5
        end
    end
    return left, bottom, left + f._width, bottom + f._height
end

-- The shown cells' bounds, by group headers; no two shown tiles overlap.
local function tiles()
    local list = {}
    for _, cells in ipairs({ L.cells, GRF.Profile().showPets and L.petCells or {} }) do
        for _, c in ipairs(cells) do
            if c._shown and c:GetAttribute("unit") then
                local l, b, r, t = screen(c)
                list[#list + 1] = { unit = c:GetAttribute("unit"), l = l, b = b, r = r, t = t }
            end
        end
    end
    return list
end
local function overlap()
    local list = tiles()
    for i, a in ipairs(list) do
        for j = i + 1, #list do
            local o = list[j]
            if a.l < o.r - 0.01 and o.l < a.r - 0.01 and a.b < o.t - 0.01 and o.b < a.t - 0.01 then
                return a.unit .. " over " .. o.unit
            end
        end
    end
end
-- The grid's columns from the left, each "unit,unit" from the top.
local function columns()
    local at, xs = {}, {}
    for _, e in ipairs(tiles()) do
        if not e.unit:find("pet") then
            local x = math.floor(e.l + 0.5)
            if not at[x] then at[x] = {}; xs[#xs + 1] = x end
            table.insert(at[x], e)
        end
    end
    table.sort(xs)
    local out = {}
    for _, x in ipairs(xs) do
        table.sort(at[x], function(a, b) return a.t > b.t end)
        local names = {}
        for _, e in ipairs(at[x]) do names[#names + 1] = (e.unit:gsub("raid", "")) end
        out[#out + 1] = table.concat(names, ",")
    end
    return table.concat(out, " | "), xs
end
-- A raid by group: sizes[g] members of group g, numbered in order.
local function raidOf(sizes)
    WoW.raid = {}
    for i = 1, 40 do WoW.units["raid" .. i] = nil end
    local i = 0
    for g = 1, 8 do
        for _ = 1, sizes[g] or 0 do
            i = i + 1
            WoW.SetUnit("raid" .. i, { name = "Raider " .. i, class = "WARRIOR", player = true })
            WoW.raid["raid" .. i] = { index = i, subgroup = g }
        end
    end
end

-- The model agrees with each header's own size, the cells are on the grid's
-- rectangle as announced, and the anchors hold.
local function agrees(label, wantN)
    local n = shown(L.cells)
    if wantN then eq(n, wantN, label .. ": cells shown") end
    for k, hd in ipairs(L.headers) do
        local mine = 0
        for i = 1, 5 do if hd:GetAttribute("child" .. i):GetAttribute("unit") then mine = mine + 1 end end
        local w, h = Lay.HeaderSize(L.set, mine, L.cellW, L.cellH)
        -- An empty group's header waits 0.1 wide.
        if L.set == Lay.COLUMNS and mine == 0 then w = 0.1 end
        check(math.abs(hd._width - w) < 0.01 and math.abs(hd._height - h) < 0.01,
            string.format("%s: header %d is %sx%s, the model %sx%s", label, k, hd._width, hd._height, w, h))
    end
    local s = Lay._test.geometry()
    local l, r, t = math.huge, -math.huge, -math.huge
    for _, e in ipairs(tiles()) do
        if not e.unit:find("pet") then l, r, t = math.min(l, e.l), math.max(r, e.r), math.max(t, e.t) end
    end
    check(math.abs(l - s.gridL) < 0.01 and math.abs(r - s.gridL - s.gridW) < 0.01 and math.abs(t - s.top) < 0.01,
        string.format("%s: cells %s..%s top %s, the grid %s..%s top %s", label, l, r, t, s.gridL, s.gridL + s.gridW, s.top))
    eq(overlap(), nil, label .. ": no tile over another")
    local ok, why = anchorsOk()
    check(ok, label .. ": " .. tostring(why))
end

-- Built by the client's code: 40 cells each, named by it.
eq(#L.cells .. " " .. #L.petCells, "40 40", "the client's code precreated 40 cells and 40 pet cells")
eq(L.cells[1]._name, "GlassRaidFramesGridGroup1UnitButton1", "named by the client's code")
agrees("solo, show-solo on", 1)
eq(L.cells[1]:GetNumPoints(), 1, "after precreation, the shown cell has its point only")

-- A party: the row, in INDEX order (party pets sit under their owners).
for size = 1, 4 do
    party(size)
    roster()
    eq(L.set.name, "row", "a party of " .. (size + 1) .. ": the row")
    agrees("a party of " .. (size + 1), size + 1)
end
local _, units = shown(L.cells)
eq(table.concat(units, ","), "player,party1,party2,party3,party4", "the player, then party1..4")

-- Raids of full groups: the row up to 5, a column a group above, 80 wide
-- from 5 columns.
for _, n in ipairs({ 2, 5, 6, 10, 11, 20, 21, 25, 40 }) do
    raid(n)
    roster()
    eq(L.set.name, n > 5 and "columns" or "row", "a raid of " .. n .. ": the " .. (n > 5 and "columns" or "row"))
    eq(L.cellW, n >= 21 and 80 or 96, "a raid of " .. n .. ": the cell width")
    agrees("a raid of " .. n, n)
end
eq(L.grid._width, 8 * 80 + 7 * 6, "40: 8 columns of 80")

-- A column is a raid group (#110): a short group keeps its empty spots, an
-- empty one takes no column.
raidOf({ 5, 4, 5, 5 })
roster()
agrees("19 with a short group 2", 19)
eq(columns(), "1,2,3,4,5 | 6,7,8,9 | 10,11,12,13,14 | 15,16,17,18,19", "each group in its own column")
eq(L.cellW, 96, "4 columns: full-width cells")
raidOf({ 5, 0, 5 })
roster()
agrees("groups 1 and 3", 10)
eq(L.grid._width, 96 + 6 + 96, "groups 1 and 3: two columns, no gap for group 2")
raidOf({ 0, 3, 0, 0, 0, 0, 0, 4 })
roster()
agrees("groups 2 and 8", 7)
eq(columns(), "1,2,3 | 4,5,6,7", "no group 1: group 2 first")
raidOf({ 1, 1, 1, 1, 1, 1, 1, 1 })
roster()
agrees("8 groups of one", 8)
eq(L.cellW, 80, "more than 4 columns: narrow cells, however few the members")

-- In combat the columns in use stay where they are; a group that empties
-- leaves its place, one that gets its first member shows right of the pets.
for _, pets in ipairs({ false, true }) do
    GRF.Settings.SetShowPets(pets)
    raidOf({ 5, 4, 1 })
    WoW.SetUnit("raidpet1", { name = "Pet" })
    roster()
    local label = pets and "pets on: " or "pets off: "
    local _, xs = columns()
    WoW.enterCombat()
    WoW.raid.raid10.subgroup = 4
    roster()
    local cols, xs2 = columns()
    eq(cols, "1,2,3,4,5 | 6,7,8,9 | 10", label .. "moved to an empty group in combat: shown, in a column of its own")
    check(xs2[1] == xs[1] and xs2[2] == xs[2], label .. "the others didn't move")
    eq(overlap(), nil, label .. "over nobody")
    WoW.raid.raid9.subgroup = 4
    WoW.raid.raid1.subgroup = 2
    roster()
    eq(columns(), "2,3,4,5 | 1,6,7,8 | 9,10", label .. "moves between groups follow at once")
    eq(#WoW.blocked, 0, label .. "nothing blocked")
    WoW.leaveCombat()
    agrees(label .. "after combat", 10)
    WoW.units.raidpet1 = nil
end
GRF.Settings.SetShowPets(false)

-- A group that gets its first member in combat is on screen, whichever it is
-- and however narrow the screen, and so are all of them at once (Codex P2 on
-- #111: group 8 waited behind five empty columns, off a 1280 screen).
local function offScreen()
    for _, e in ipairs(tiles()) do
        if e.l < 0 or e.r > UIParent._width or e.b < 0 or e.t > UIParent._height then
            return string.format("%s at %.1f..%.1f", e.unit, e.l, e.r)
        end
    end
end
GRF.Settings.SetShowPets(true)
for _, case in ipairs({ { 1024, "hud" }, { 1280, "hud" }, { 2133, "hud" }, { 1280, "side" }, { 1280, "side", 900 } }) do
    UIParent._width = case[1]
    GRF.Settings.SetLayoutMode(case[2])
    -- A side grid dragged over to the right: the room is on its left.
    GRF.Profile().layoutPos = case[3] and { side = { x = case[3], y = 400 } } or nil
    local label = case[1] .. " " .. case[2] .. (case[3] and " dragged" or "")
    for g = 3, 9 do   -- 9: all six at once
        raidOf({ 5, 5 })
        WoW.SetUnit("raidpet1", { name = "Pet" })
        roster()
        eq(offScreen(), nil, label .. ": the grid is on screen")
        local _, xs = columns()
        WoW.enterCombat()
        if g < 9 then WoW.raid.raid10.subgroup = g
        else for i = 5, 10 do WoW.raid["raid" .. i].subgroup = i - 2 end end
        roster()
        local into = g < 9 and "group " .. g or "every group"
        eq(shown(L.cells), 10, label .. ", into " .. into .. ": everyone shown")
        eq(offScreen(), nil, label .. ", into " .. into .. ": on screen")
        eq(overlap(), nil, label .. ", into " .. into .. ": over nobody, pets included")
        local still = 0
        for _, x in ipairs(select(2, columns())) do if x == xs[1] or x == xs[2] then still = still + 1 end end
        eq(still, g < 9 and 2 or 1, label .. ", into " .. into .. ": the columns in use didn't move")
        eq(#WoW.blocked, 0, label .. ": nothing blocked")
        WoW.leaveCombat()
    end
end
-- The pets gain a column in combat while a waiting group is shown (Codex P2
-- on #111: the 11th pet pushed group 4 to x=996-1092 of 1024). Wherever the
-- side grid is, as long as it fits with its pets.
UIParent._width = 1024
GRF.Settings.SetLayoutMode("side")
local function petsTo(n)
    for i = 1, 40 do WoW.units["raidpet" .. i] = nil end
    for i = 1, n do WoW.SetUnit("raidpet" .. i, { name = "Pet " .. i }) end
end
for x = 0, 654, 109 do
    for _, at in ipairs(x == 545 and { 545, 550 } or { x }) do
        GRF.Profile().layoutPos = { side = { x = at, y = 400 } }
        raidOf({ 5, 5, 5 })
        petsTo(10)
        roster()
        eq(offScreen(), nil, "grid at " .. at .. ", 10 pets: on screen")
        WoW.enterCombat()
        WoW.raid.raid15.subgroup = 4
        roster()
        eq(offScreen(), nil, "grid at " .. at .. ", group 4 joined: on screen")
        petsTo(11)
        WoW.layoutHeaders()
        WoW.fire("UNIT_PET", "raid11")
        eq(shown(L.petCells), 11, "the 11th pet is shown in combat")
        local e
        for _, t in ipairs(tiles()) do if t.unit == "raid15" then e = t end end
        check(e and e.l >= 0 and e.r <= 1024, string.format("grid at %d, the 11th pet: group 4 stays on screen (%s..%s)", at,
            tostring(e and e.l), tostring(e and e.r)))
        eq(overlap(), nil, "grid at " .. at .. ", the 11th pet: over nobody")
        eq(#WoW.blocked, 0, "nothing blocked")
        WoW.leaveCombat()
    end
end
petsTo(1)
UIParent._width = 1280
GRF.Settings.SetLayoutMode("side")

-- Moving the grid chooses the side again: when the drag is saved, and when
-- combat starts in the middle of one.
raidOf({ 5, 5 })
roster()
GRF.Profile().layoutPos = nil
Lay.Refresh()
local x0, y0 = GRF.Header.PositionOf()
for _, save in ipairs({ true, false }) do
    GRF.Header.SetPosition(x0 + 870, y0, save)
    WoW.enterCombat()
    if not save then GRF.Header.SetPosition(x0 + 870, y0, true) end   -- the mover's save as combat starts
    WoW.raid.raid10.subgroup = 8
    roster()
    eq(offScreen(), nil, "dragged to the right edge, " .. (save and "saved" or "interrupted by combat") .. ": on screen")
    eq(#WoW.blocked, 0, "nothing blocked")
    WoW.leaveCombat()
    WoW.raid.raid10.subgroup = 2
    GRF.Profile().layoutPos = nil
    roster()
end
WoW.units.raidpet1 = nil
UIParent._width = 1920
GRF.Settings.SetShowPets(false)
GRF.Settings.SetLayoutMode("hud")

-- The row grows in combat about its centre in the HUD, rightward at the side.
for _, mode in ipairs({ "hud", "side" }) do
    GRF.Settings.SetLayoutMode(mode)
    raidOf({ 2 })
    roster()
    local _, xs = columns()
    WoW.enterCombat()
    raidOf({ 4 })
    roster()
    local _, xs2 = columns()
    eq(#xs2, 4, mode .. ": the row grew in combat")
    eq(xs2[1], xs[1] - (mode == "hud" and 102 or 0), mode .. ": and kept its " .. (mode == "hud" and "centre" or "left edge"))
    WoW.leaveCombat()
end

-- A party that becomes a raid in combat and outgrows the row: rows above it,
-- everyone listed, the first row where it was.
for _, mode in ipairs({ "hud", "side" }) do
    GRF.Settings.SetLayoutMode(mode)
    raidOf({ 3, 2 })
    roster()
    agrees("a raid of 5 in two groups, " .. mode, 5)
    local _, xs = columns()
    WoW.enterCombat()
    raidOf({ 5, 5, 2 })
    roster()
    eq(L.set.name, "row", "the row stays in combat")
    eq(shown(L.cells), 12, mode .. ": 12 in rows, nobody cut off")
    local cols, xs2 = columns()
    eq(cols, "11,6,1 | 12,7,2 | 8,3 | 9,4 | 10,5", mode .. ": rows stacked upward")
    eq(xs2[1], xs[1], mode .. ": the first row didn't move")
    raidOf({ 40 / 8, 5, 5, 5, 5, 5, 5, 5 })
    roster()
    eq(shown(L.cells), 40, mode .. ": all 40 listed")
    eq(overlap(), nil, mode .. ": no tile over another")
    eq(#WoW.blocked, 0, "nothing blocked")
    WoW.leaveCombat()
    agrees(mode .. ": after combat", 40)
end
GRF.Settings.SetLayoutMode("hud")

-- Raid pets: columns of 10 on the grid's right; the model's union counts them.
GRF.Settings.SetShowPets(true)
raid(12)
for i = 1, 12 do WoW.SetUnit("raidpet" .. i, { name = "Pet " .. i }) end
roster()
eq(shown(L.petCells), 12, "12 raid pets shown")
local pw, ph = Lay.HeaderSize(Lay.PETS, 12, 64, 28)
check(L.pets._width == pw and L.pets._height == ph, "the pet header's size: " .. L.pets._width .. "x" .. L.pets._height)
local s = GRF.LayoutState()
eq(s.w, L.grid._width + 6 + pw, "the union is the grid, the gap and the pets' own width")
for i = 1, 12 do WoW.units["raidpet" .. i] = nil end

-- In combat the client re-lists everyone under the set it has: a raid that
-- falls back to a party keeps the columns, and still lists the party. With
-- show-solo off, which would list a party too (GlassUI#30).
GRF.Settings.SetShowSolo(false)
raid(6)
roster()
WoW.enterCombat()
WoW.raid = nil
for i = 1, 6 do WoW.units["raid" .. i] = nil end
for i = 1, 4 do WoW.units["party" .. i] = nil end
party(1)
roster()
eq(L.set.name, "columns", "in combat the columns stay")
local n
n, units = shown(L.cells)
eq(table.concat(units, ","), "player,party1", "and the party is still listed (showParty kept on)")
raid(2)
roster()
n, units = shown(L.cells)
eq(table.concat(units, ","), "raid1,raid2", "converted in combat: the raid is listed")
eq(#WoW.blocked, 0, "nothing blocked")
WoW.leaveCombat()
eq(L.set.name, "row", "after combat: the row")
agrees("after combat", 2)

-- Back and forth: the batch clears the old set's anchors every time.
for _, n2 in ipairs({ 7, 3, 12, 1 }) do
    raid(n2)
    roster()
    agrees("swap to a raid of " .. n2, n2)
end

-- #119: the client's header sets every child's unit again at each reflow.
-- The same token for the same person rebinds no auras and repaints nothing;
-- someone moving rebinds only the tiles whose person changed.
raidOf({ 5, 5, 2 })
roster()
local sets = 0
for _, c in ipairs(L.cells) do
    c:HookScript("OnAttributeChanged", function(_, k) if k == "unit" then sets = sets + 1 end end)
end
local function rebinds()
    local n = 0
    for _, c in ipairs(L.cells) do n = n + c.grfInd.rebinds end
    return n
end
GRF.Engine._test.flusher._scripts.OnUpdate(GRF.Engine._test.flusher)
local before = rebinds()
roster()
check(sets >= 12, "the client set every member's unit again (" .. sets .. " sets)")
eq(rebinds(), before, "a reflow that moved nobody rebinds no auras")
local repainted = 0
local dirty = GRF.Engine._test.dirty()
for _, c in ipairs(L.cells) do if dirty[c] and dirty[c].health then repainted = repainted + 1 end end
eq(repainted, 0, "and repaints no group tile in full")
WoW.raid.raid12.subgroup = 1   -- raid12 and raid5 swap groups 1 and 3
WoW.raid.raid5.subgroup = 3
roster()
-- Group 1's fifth cell (raid5 -> raid12) and group 3's two (raid11, raid12 -> raid5, raid11).
eq(rebinds() - before, 3, "a swap rebinds only the three tiles that changed person")

check(next(GRF.paintFailures) == nil, "no failures recorded")
done("test_layout_client")
