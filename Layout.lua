-- Layout.lua: the group layout (#69). The plan is Glass UI's
-- docs/GROUP-LAYOUT.md; what it rests on was measured on 70450
-- (docs/FOREVER-PROBE.md item 14).
--
-- Eight SecureGroupHeaderTemplates of 5 cells in one container, sized by the
-- group: up to 5 members a row, more in columns, one per raid group in use
-- (#110: one header listing everyone closed a short group's column with the
-- next group's members). The set is chosen by member count out of combat.
-- Cells are the role's saved size (96x60 by default), 80/96 as wide with more
-- than 4 columns.
-- Pets: in a raid, a raid-only pet header in columns of 10 on the grid's
-- right edge, one column always reserved while pets show; in a party, five
-- fixed buttons under their owners, behind a visibility driver.
-- Placed on a baseline: centred above the action bars (the HUD) or at the
-- side. In combat nothing of ours moves; the client's own reflow does: the
-- row grows upward, and a group that gets its first member in combat shows
-- beside the grid and its pets. Every change waits in the combat queue and is reconciled
-- once after combat.
--
-- Layout.Install puts these functions over Header's at ADDON_LOADED when the
-- layout is on, so every caller keeps calling Header. Header.lua stays the
-- legacy branch (db.groupLayout = false, after /reload).

GlassRaidFrames = GlassRaidFrames or {}
local GRF = GlassRaidFrames
local API, Header = GRF.API, GRF.Header
local Layout = {}
GRF.Layout = Layout

Layout.CELL_W, Layout.CELL_H = 96, 60
Layout.GROUPS, Layout.PER_GROUP = 8, 5
Layout.TIER = 5                  -- from this many columns, cells narrow (21 members in full groups)
Layout.TIER_RATIO = 80 / 96
Layout.GAP = 6
Layout.ROW_MAX = 5               -- up to this many members: the row
Layout.PET_W, Layout.PET_H, Layout.PET_GAP = 64, 28, 4
Layout.PETS_PER_COLUMN, Layout.PET_COLUMNS = 10, 4
Layout.COUNT = 40                -- grid (8 x 5) and raid-pet children, precreated
Layout.PARTY_PET_H = 30
Layout.BASE = 152 / 1080         -- the baseline, a fraction of UIParent's height
Layout.ROW_LIFT = 68             -- the row's bottom over the baseline, raw units
Layout.SIDE_MARGIN = 30
Layout.SIDE_BASE = -93           -- the side baseline, from UIParent's middle
Layout.MODES = { hud = true, side = true }
Layout.PARTY_PETS = { "pet", "partypet1", "partypet2", "partypet3", "partypet4" }

-- The party pets' driver. [group:raid] reads false in combat; a unit test
-- doesn't (runs #238 and #240). Without "show solo", a lone pet would sit
-- under no cell.
Layout.DRIVER = "[@raid1,exists] hide; show"
Layout.DRIVER_NO_SOLO = "[@raid1,exists] hide; [@party1,exists] show; hide"

-- Every attribute a set states, so a swap leaves nothing of the other (a key
-- a set leaves out is cleared). showSolo is the player's setting; groupFilter
-- and startingIndex are each header's own (attribute()).
Layout.KEYS = { "showRaid", "showParty", "showPlayer", "showSolo", "groupFilter", "startingIndex", "point",
    "xOffset", "yOffset", "unitsPerColumn", "maxColumns", "columnAnchorPoint", "columnSpacing" }
-- Both sets keep the other kind's attributes on: a group that changes kind in
-- combat still lists everyone (RAID is checked first).
-- The columns: header k lists raid group k. A party counts as group 1
-- (SecureGroupHeaders.lua:318), so only header 1 lists one.
Layout.COLUMNS = { name = "columns", showRaid = true, showParty = true, showPlayer = true,
    point = "TOP", xOffset = 0, yOffset = -Layout.GAP, unitsPerColumn = 5, maxColumns = 1 }
-- The row: every header lists everyone, header k from the (5k-4)th on, so a
-- group that grows past 5 in combat goes on in rows above. A party in INDEX
-- order (player, party1..4) keeps the party pets under their owners.
Layout.ROW = { name = "row", showRaid = true, showParty = true, showPlayer = true,
    point = "LEFT", xOffset = Layout.GAP, yOffset = 0, unitsPerColumn = 5, maxColumns = 1 }
Layout.PETS = { showRaid = true, point = "TOP", xOffset = 0, yOffset = -Layout.PET_GAP,
    unitsPerColumn = Layout.PETS_PER_COLUMN, maxColumns = Layout.PET_COLUMNS, columnAnchorPoint = "LEFT",
    columnSpacing = Layout.GAP }

-- What is built and applied (nil before the build).
local L = { headers = {}, cells = {}, petCells = {}, partyPets = {} }

local function sane(v) return type(v) == "number" and v == v and v > -10000 and v < 10000 end

local function clamp(v, lo, hi)
    if type(v) ~= "number" or v ~= v then return nil end
    return math.max(lo, math.min(hi, math.floor(v + 0.5)))
end

local function profile(role)
    return GRF.db and role and GRF.db.profiles[role] or nil
end

local function members()
    local ok, n = pcall(GetNumGroupMembers)
    if not ok or API.IsSecret(n) or type(n) ~= "number" then return 0 end
    return n
end

local function showSolo() return GRF.db and GRF.db.showSolo == true end

local function petsOn()
    local prof = profile(GRF.role)
    return prof ~= nil and prof.showPets == true
end

--------------------------------------------------------------------------------
-- Settings read
--------------------------------------------------------------------------------

function Layout.DefaultMode(role) return role == "HEALER" and "hud" or "side" end

-- "hud" (centred above the action bars) or "side", per role.
function Layout.ModeOf(role)
    local prof = profile(role)
    local m = prof and prof.layout
    if Layout.MODES[m] then return m end
    return Layout.DefaultMode(role)
end

-- The role's saved cell (its size at up to 20 members), validated.
function Layout.TileSize()
    local prof = profile(GRF.role)
    local s = prof and prof.size
    local w = type(s) == "table" and clamp(s.w, Header.MIN_W, Header.MAX_W)
    local h = type(s) == "table" and clamp(s.h, Header.MIN_H, Header.MAX_H)
    return w or Layout.CELL_W, h or Layout.CELL_H
end

-- The cell for a grid of so many columns: narrower from 5, so the widest
-- grid is 8 narrow columns however the raid is spread over its groups.
function Layout.CellSize(columns)
    local w, h = Layout.TileSize()
    if columns >= Layout.TIER then w = math.floor(w * Layout.TIER_RATIO + 0.5) end
    return w, h
end

-- The set for the group as it is, by member count.
function Layout.WantSet()
    return members() > Layout.ROW_MAX and Layout.COLUMNS or Layout.ROW
end

--------------------------------------------------------------------------------
-- Geometry, in UIParent units from its bottom-left
--------------------------------------------------------------------------------

-- The size the client's configureChildren gives a header showing n cells of
-- w x h with this set (SecureGroupHeaders.lua:133-258; measured identical,
-- run #238). No cells: the header's minimum size.
function Layout.HeaderSize(set, n, w, h)
    local vertical = set.point == "TOP" or set.point == "BOTTOM"
    if n <= 0 then
        if vertical then return w, 0.1 end
        return 0.1, h
    end
    local per, cols = set.unitsPerColumn, 1
    if per and n > per then cols = math.min(math.ceil(n / per), set.maxColumns or 1) else per = n end
    local gap = vertical and math.abs(set.yOffset or 0) or math.abs(set.xOffset or 0)
    local cw, ch
    if vertical then cw, ch = w, per * h + (per - 1) * gap else cw, ch = per * w + (per - 1) * gap, h end
    if cols > 1 then
        local ca = set.columnAnchorPoint
        if ca == "LEFT" or ca == "RIGHT" then cw = cw + (cols - 1) * (cw + set.columnSpacing)
        else ch = ch + (cols - 1) * (ch + set.columnSpacing) end
    end
    return cw, ch
end

-- The whole grid: the row (more than 5 only after joins in combat), or one
-- column of 5 per group in use, a short group's empty spots included.
function Layout.GridSize(set, n, columns, w, h)
    if set == Layout.COLUMNS then
        columns = math.max(1, columns)
        return columns * w + (columns - 1) * Layout.GAP, Layout.PER_GROUP * h + (Layout.PER_GROUP - 1) * Layout.GAP
    end
    local rows = math.max(1, math.ceil(n / Layout.PER_GROUP))
    return (Layout.HeaderSize(set, math.min(n, Layout.PER_GROUP), w, h)), rows * h + (rows - 1) * Layout.GAP
end

local function units(list)
    local n = 0
    for _, c in ipairs(list) do if c:GetAttribute("unit") ~= nil then n = n + 1 end end
    return n
end

-- Whether a header lists anyone (the client fills its children from the first).
local function inUse(h)
    local first = h:GetAttribute("child1")
    return first ~= nil and first:GetAttribute("unit") ~= nil
end

-- The columns the group takes: 0 for the row, else the groups in use.
local function columnsInUse()
    local n = 0
    if L.set == Layout.COLUMNS then
        for _, h in ipairs(L.headers) do if inUse(h) then n = n + 1 end end
    end
    return n
end

-- GlassActionBars' side bars (its #37; GROUP-LAYOUT.md 5c): the right edge
-- of the bars docked at the screen's left, in UIParent units, or 0 (no bar,
-- no GlassActionBars, or nothing usable yet).
function Layout.LeftEdge()
    local gab = rawget(_G, "GlassActionBars")
    local fn = type(gab) == "table" and rawget(gab, "EdgeState")
    if type(fn) ~= "function" then return 0 end
    local ok, e = pcall(fn)
    local v = ok and type(e) == "table" and e.left
    if API.IsSecret(v) or type(v) ~= "number" or v ~= v or v < 0 or v > UIParent:GetWidth() / 2 then return 0 end
    return v
end

-- The baseline's anchor point for a mode: x is the union's centre (hud) or
-- left edge (side, clear of GlassActionBars' side bars), y the baseline.
local function defaultAnchor(mode)
    local W, H = UIParent:GetWidth(), UIParent:GetHeight()
    if mode == "hud" then return W / 2, H * Layout.BASE end
    return Layout.LeftEdge() + Layout.SIDE_MARGIN, H / 2 + Layout.SIDE_BASE
end

-- A drag in progress, else the role's save for the mode, else the default.
local function anchorFor(mode)
    if L.live then return L.live[1], L.live[2] end
    local prof = profile(GRF.role)
    local p = prof and type(prof.layoutPos) == "table" and prof.layoutPos[mode]
    if type(p) == "table" and sane(p.x) and sane(p.y) then return p.x, p.y end
    return defaultAnchor(mode)
end

-- Where everything goes for the applied set and the roster as the headers
-- list it now: the grid's rectangle and the union with the pets. `mock`
-- ({ set, n, columns, pets, cellW, cellH }) describes a raid that isn't there: the
-- preview.
local function geometry(mock)
    local set, cw, ch = L.set, L.cellW, L.cellH
    local n, columns = units(L.cells), columnsInUse()
    if mock then set, n, columns, cw, ch = mock.set, mock.n, mock.columns, mock.cellW, mock.cellH end
    local gw, gh = Layout.GridSize(set, n, columns, cw, ch)
    local mode = Layout.ModeOf(GRF.role)
    local ax, ay = anchorFor(mode)
    local gy = ay + (set == Layout.ROW and Layout.ROW_LIFT or 0)
    local raid = mock ~= nil or IsInRaid() == true
    local pets = petsOn()
    -- One pet column always kept in a raid (a first pet in combat lands in
    -- room already left), more as the pets need them.
    local petCols, petRows = 0, 0
    if pets and raid and n > 0 then
        local np = mock and mock.pets or units(L.petCells)
        petCols = math.max(1, math.min(Layout.PET_COLUMNS, math.ceil(np / Layout.PETS_PER_COLUMN)))
        petRows = math.min(np, Layout.PETS_PER_COLUMN)
    end
    local block = petCols > 0 and (Layout.GAP + petCols * Layout.PET_W + (petCols - 1) * Layout.GAP) or 0
    local gl = mode == "hud" and ax - (gw + block) / 2 or ax
    local top = gy + gh
    local b = gy
    if petRows > 0 then b = math.min(b, top - (petRows * Layout.PET_H + (petRows - 1) * Layout.PET_GAP)) end
    -- The party's pet row under the cells.
    if pets and set == Layout.ROW and not raid and n > 0 then b = gy - Layout.GAP - Layout.PARTY_PET_H end
    local s = { mode = mode, ax = ax, ay = ay, gridL = gl, gridB = gy, gridW = gw, gridH = gh,
        l = gl, b = b, w = gw + block, h = top - b, top = top, base = ay, petCols = petCols }
    if n == 0 then s.w, s.h = 0, 0 end   -- nothing shown: other addons keep their own places
    return s
end

--------------------------------------------------------------------------------
-- Applying (out of combat)
--------------------------------------------------------------------------------

-- Re-setting an attribute to the value it has re-lays the header (measured,
-- run #238).
local function relay(h) h:SetAttribute("point", h:GetAttribute("point")) end

-- Header k's value for an attribute of a set (no k: the raid pets' header).
local function attribute(set, key, k)
    if key == "showSolo" then return showSolo() end
    if key == "groupFilter" and set == Layout.COLUMNS then return tostring(k) end
    if key == "startingIndex" then return set == Layout.ROW and (k - 1) * Layout.PER_GROUP + 1 or 1 end
    return set[key]
end

local function setAll(h, set, k)
    for _, key in ipairs(Layout.KEYS) do h:SetAttribute(key, attribute(set, key, k)) end
end

-- The orientation batch, per header: _ignore on, the complete set, every
-- child's anchors cleared (the client clears only the unused ones, and a
-- shown cell would keep its old anchor beside the new), _ignore off, one
-- refresh.
local function applySet(set)
    for k, h in ipairs(L.headers) do
        h:SetAttribute("_ignore", "attributeChanges")
        setAll(h, set, k)
        for i = 1, Layout.PER_GROUP do
            local c = h:GetAttribute("child" .. i)
            if c then c:ClearAllPoints() end
        end
        h:SetAttribute("_ignore", nil)
    end
    L.set = set
    for _, h in ipairs(L.headers) do relay(h) end
end

-- The headers in their container, and the raid pets on the grid's right edge.
-- The row: header 1 on the container's bottom, so it stays centred as it
-- grows in combat, the others stacked above. The columns: the groups in use
-- from the left. The empty groups wait in line right of the pets, or left of
-- the grid once the screen has no room for another column on the right: one
-- that gets a member in combat is on screen and covers nobody, and takes its
-- column after it. A waiting header is 0.1 wide (minWidth; the client's
-- default is a whole cell), so the next one isn't pushed away. A group in use
-- that empties in combat keeps its width: nothing beside it moves.
-- `s` is geometry()'s answer.
local function arrange(s)
    local headers, g = L.headers, L.grid
    -- All cleared first: an old anchor could close a loop with a new one.
    for _, h in ipairs(headers) do h:ClearAllPoints() end
    if L.pets then L.pets:ClearAllPoints() end
    local edge, waiting, leftEdge = headers[1], {}, nil
    if L.set == Layout.ROW then
        local p = Layout.ModeOf(GRF.role) == "hud" and "BOTTOM" or "BOTTOMLEFT"
        headers[1]:SetPoint(p, g, p, 0, 0)
        for k = 2, #headers do headers[k]:SetPoint("BOTTOMLEFT", headers[k - 1], "TOPLEFT", 0, Layout.GAP) end
    else
        local x, any = 0, columnsInUse() > 0
        for k, h in ipairs(headers) do
            local used = inUse(h) or (k == 1 and not any)
            local min = not used and 0.1 or nil
            if h:GetAttribute("minWidth") ~= min then h:SetAttribute("minWidth", min) end
            if used then
                h:SetPoint("TOPLEFT", g, "TOPLEFT", x, 0)
                x, edge, leftEdge = x + L.cellW + Layout.GAP, h, leftEdge or h
            else
                waiting[#waiting + 1] = h
            end
        end
    end
    -- One secure frame to another: the pets follow the row's own resize in
    -- combat (M2, run #238).
    if L.pets then
        L.pets:SetPoint("TOPLEFT", edge, "TOPRIGHT", Layout.GAP, 0)
        if petsOn() then edge = L.pets end
    end
    -- Room as if every waiting group filled up in combat. The pets can gain
    -- columns in combat too, and push the line on their right along: a group
    -- goes there only with room for all of them, else left of the grid, and
    -- only then right as the pets are now.
    local step = L.cellW + Layout.GAP
    local left, right = s.l, UIParent:GetWidth() - s.l - s.w
    local growth = petsOn() and (Layout.PET_COLUMNS - s.petCols) * (Layout.PET_W + Layout.GAP) or 0
    for _, h in ipairs(waiting) do
        if right - growth >= step or (left < step and right >= math.min(step, left)) then
            h:SetPoint("TOPLEFT", edge, "TOPRIGHT", Layout.GAP, 0)
            edge, right = h, right - step
        else
            h:SetPoint("TOPRIGHT", leftEdge, "TOPLEFT", -Layout.GAP, 0)
            leftEdge, left = h, left - step
        end
    end
end

-- Resize tiles; one tile's relayout failing never stops the rest.
local function resizeAll(list, w, h)
    for _, child in ipairs(list) do
        child:SetSize(w, h)
        if child.relayout then
            local ok, err = pcall(child.relayout, child)
            if not ok then API.Fail("relayout", err) end
        end
    end
end

-- The raid-pet header shown with the role's pets; the party pets' driver for
-- the set (the driver alone owns the holder: a Hide() would fight it).
local function applyPets()
    local on = petsOn()
    if L.pets and L.pets:IsShown() ~= on then
        L.pets:SetShown(on)
        -- Hidden, the header stops updating its children: release their
        -- units; shown, re-sync from what it assigned.
        for _, child in ipairs(L.petCells) do
            Header.UnitChanged(child, "unit", on and child:GetAttribute("unit") or nil)
        end
    end
    if not L.holder then return end
    -- The same for the party pets' fixed tokens: nothing paints them while off.
    if L.partyOn ~= on then
        L.partyOn = on
        for _, b in ipairs(L.partyPets) do Header.UnitChanged(b, "unit", on and b:GetAttribute("unit") or nil) end
    end
    local want = "hide"
    if on and L.set == Layout.ROW then want = showSolo() and Layout.DRIVER or Layout.DRIVER_NO_SOLO end
    if want == L.driver then return end
    local ok, err = pcall(RegisterStateDriver, L.holder, "visibility", want)
    if ok then L.driver = want else API.Fail("party pets", err) end
end

-- The state others read, and the insecure box (the mover's target) on its
-- union.
local function setState(s)
    L.state = s
    local bw, bh = Layout.Size()
    L.box:ClearAllPoints()
    L.box:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", s.l, s.b)
    L.box:SetSize(bw, bh)
end

-- The grid's container on its anchor, at the grid's size, and the headers in
-- it. At each step of a drag too: combat can start in the middle of one, and
-- the waiting groups' side depends on where the grid is.
local function place()
    local s = geometry()
    arrange(s)
    local g = L.grid
    g:ClearAllPoints()
    g:SetSize(s.gridW, s.gridH)
    if s.mode == "hud" then
        g:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", s.gridL + s.gridW / 2, s.gridB)
    else
        g:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", s.gridL, s.gridB)
    end
    setState(s)
end

--------------------------------------------------------------------------------
-- The glide (GROUP-LAYOUT.md 5): hitboxes snap, visuals glide. Before an
-- out-of-combat change, each shown tile's body is read where it is on
-- screen; after it, the body is offset back there from its tile's new place
-- and eased to it, as GlassUnitFrames' zoom: 0.3 s, cubic ease-out. A change
-- mid-glide starts again from where the body is. Bodies are insecure, and
-- nothing protected anchors to one. In combat nothing of ours moves: the
-- header's own reflow snaps.
--------------------------------------------------------------------------------

Layout.GLIDE = 0.3
local gliding = {}   -- tile -> { dx, dy, t }
local glider = CreateFrame("Frame")
glider:Hide()

local function coord(v)
    if API.IsSecret(v) or type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
end

-- A body offset from its tile (in the tile's own units: a body has its scale).
local function offset(b, dx, dy)
    local body = b.body
    body:ClearAllPoints()
    if dx == 0 and dy == 0 then
        body:SetAllPoints(b)
        return
    end
    body:SetPoint("TOPLEFT", b, "TOPLEFT", dx, dy)
    body:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", dx, dy)
end

-- Where each shown tile's visual is now.
local function capture()
    local at = {}
    for _, b in ipairs(Layout.AllChildren()) do
        if b.body and b:IsVisible() then
            local x, y = coord(b.body:GetLeft()), coord(b.body:GetBottom())
            if x and y then at[b] = { x, y } end
        end
    end
    return at
end

-- Every visual on its tile at once (a canonical place).
function Layout.Snap()
    for b in pairs(gliding) do offset(b, 0, 0) end
    gliding = {}
    glider:Hide()
end

-- From where the visuals were to where their tiles are now. A tile that
-- wasn't shown before appears in place.
local function glideFrom(at)
    for b, from in pairs(at) do
        local x, y = coord(b:GetLeft()), coord(b:GetBottom())
        if x and y and b:IsVisible() then
            local dx, dy = from[1] - x, from[2] - y
            if math.abs(dx) >= 0.5 or math.abs(dy) >= 0.5 then
                gliding[b] = { dx = dx, dy = dy, t = 0 }
                offset(b, dx, dy)
            elseif gliding[b] then
                gliding[b] = nil
                offset(b, 0, 0)
            end
        end
    end
    if next(gliding) then glider:Show() end
end

glider:SetScript("OnUpdate", function(self, elapsed)
    for b, g in pairs(gliding) do
        g.t = g.t + elapsed
        local k = math.min(1, g.t / Layout.GLIDE)
        if k >= 1 then
            gliding[b] = nil
            offset(b, 0, 0)
        else
            local rest = (1 - k) ^ 3   -- what's left of the way: 1 - (1 - (1-k)^3)
            offset(b, g.dx * rest, g.dy * rest)
        end
    end
    if not next(gliding) then self:Hide() end
end)

-- Everything for the role and the group as they are now. Out of combat.
-- Doesn't announce: the callers do, once (as Header's functions). Glides
-- from where the visuals were, except the session's first placement.
function Layout.Apply()
    if not L.grid or InCombatLockdown() then return false end
    -- A real setting applied ends the preview (Codex P2 on #74): the caller
    -- announces the real state, once.
    Layout.ClearPreview()
    local from = L.from or (L.placed and capture())
    L.from = nil
    if L.snapNext then from, L.snapNext = nil, nil end   -- the screen changed: a canonical place
    local set = Layout.WantSet()
    -- The set first: the headers then list the group by it, and the columns
    -- in use give the cell.
    if set ~= L.set then applySet(set) end
    local cw, ch = Layout.CellSize(columnsInUse())
    local resized = cw ~= L.cellW or ch ~= L.cellH
    if resized then
        L.cellW, L.cellH = cw, ch
        resizeAll(L.cells, cw, ch)
        resizeAll(L.partyPets, cw, Layout.PARTY_PET_H)
        for _, h in ipairs(L.headers) do relay(h) end   -- a header sizes itself from child 1
    end
    for _, h in ipairs(L.headers) do
        if h:GetAttribute("showSolo") ~= showSolo() then h:SetAttribute("showSolo", showSolo()) end
    end
    applyPets()
    place()
    if from then glideFrom(from) else Layout.Snap() end
    -- Nothing glides until the loading screen has lifted: every placement
    -- before it, and the first after it, snaps (GROUP-LAYOUT.md, GlassUI#39).
    if L.settled and L.lifted then L.placed = true end
    return true
end

-- Apply and tell other addons (the layout's own triggers).
function Layout.Refresh()
    if Layout.Apply() and GRF.Announce then GRF.Announce() end
end

--------------------------------------------------------------------------------
-- Building (out of combat, the build step of the combat queue)
--------------------------------------------------------------------------------

-- Laying out n cells in several columns (the pets) gives child 1 the column
-- anchor too, and the one-column pass back to the real roster keeps it (run
-- #238): every child's anchors are cleared and the header re-laid.
local function precreate(h, n)
    local first = h:GetAttribute("startingIndex")
    h:SetAttribute("startingIndex", 1 - n)
    h:Show()
    h:SetAttribute("startingIndex", first)
    local i = 1
    while h:GetAttribute("child" .. i) do
        h:GetAttribute("child" .. i):ClearAllPoints()
        i = i + 1
    end
    relay(h)
end

local function buildPets(setup)
    local h = CreateFrame("Frame", "GlassRaidFramesRaidPets", UIParent, "SecureGroupPetHeaderTemplate")
    h:SetAttribute("template", Header.TEMPLATE)
    h:SetAttribute("templateType", "Button")
    setAll(h, Layout.PETS)
    h:SetAttribute("showSolo", nil)
    h:SetPoint("TOPLEFT", L.grid, "TOPRIGHT", Layout.GAP, 0)   -- arrange() anchors it to the last column
    precreate(h, Layout.COUNT)
    Header.Collect(h, L.petCells, setup, true)
    resizeAll(L.petCells, Layout.PET_W, Layout.PET_H)
    relay(h)
    L.pets = h
end

-- Five fixed buttons, each under its owner's cell: the client lists a party
-- as the player, then party1..4, and the row keeps that order in header 1.
local function buildPartyPets(setup)
    local holder = CreateFrame("Frame", "GlassRaidFramesPartyPets", UIParent)
    L.holder = holder
    for k, unit in ipairs(Layout.PARTY_PETS) do
        local b = CreateFrame("Button", "GlassRaidFramesPartyPet" .. k, holder, Header.TEMPLATE)
        b:SetAttribute("unit", unit)
        b.isPet = true
        b:SetPoint("TOP", L.cells[k], "BOTTOM", 0, -Layout.GAP)
        RegisterUnitWatch(b)
        L.partyPets[k] = b
        Header.Dress(b, setup)
    end
end

function Layout.Build(setup)
    if L.grid then return end
    local g = CreateFrame("Frame", "GlassRaidFramesGrid", UIParent)
    L.grid = g
    L.set = Layout.WantSet()
    g:SetSize(Layout.CELL_W, Layout.CELL_H)
    g:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", UIParent:GetWidth() / 2, UIParent:GetHeight() * Layout.BASE)
    for k = 1, Layout.GROUPS do
        local h = CreateFrame("Frame", "GlassRaidFramesGridGroup" .. k, g, "SecureGroupHeaderTemplate")
        h:SetAttribute("template", Header.TEMPLATE)
        h:SetAttribute("templateType", "Button")
        setAll(h, L.set, k)
        h:SetPoint("TOPLEFT", g, "TOPLEFT", 0, 0)   -- arrange() places it
        precreate(h, Layout.PER_GROUP)
        L.headers[k] = h
        Header.Collect(h, L.cells, setup)
    end
    L.box = CreateFrame("Frame", "GlassRaidFramesLayoutBox", UIParent)
    Header.container = L.box
    -- The pets must not cost the grid.
    local okP, errP = pcall(buildPets, setup)
    if not okP then API.Fail("pet header", errP) end
    local okH, errH = pcall(buildPartyPets, setup)
    if not okH then API.Fail("party pets", errH) end
    if #L.cells < Layout.COUNT then
        API.Fail("header", "precreated " .. #L.cells .. " of " .. Layout.COUNT .. " children")
    end
    if okP and #L.petCells < Layout.COUNT then
        API.Fail("pet header", "precreated " .. #L.petCells .. " of " .. Layout.COUNT .. " pet tiles")
    end
    Layout.Apply()
end

--------------------------------------------------------------------------------
-- Header's functions, for the layout
--------------------------------------------------------------------------------

Layout.ApplySize = Layout.Apply
Layout.ApplyPets = Layout.Apply

function Layout.SetShowSolo()
    if not L.grid or InCombatLockdown() then return false end
    Layout.Refresh()   -- the attribute, the driver and the union follow db.showSolo
    return true
end

-- The block a mover covers (never empty: a hidden grid still gets a handle).
function Layout.Size()
    local s = L.state
    if not s then return Layout.CELL_W, Layout.CELL_H end
    return math.max(s.w, L.cellW or Layout.CELL_W), math.max(s.h, L.cellH or Layout.CELL_H)
end

-- The union's centre as an offset from UIParent's centre, for an anchor.
local function centreFor(ax, ay)
    local s = L.state
    local bw, bh = Layout.Size()
    local W, H = UIParent:GetWidth(), UIParent:GetHeight()
    return s.l + (ax - s.ax) + bw / 2 - W / 2, s.b + (ay - s.ay) + bh / 2 - H / 2
end

function Layout.PositionOf()
    if not L.state then return 0, 0 end
    return centreFor(L.state.ax, L.state.ay)
end

function Layout.DefaultPosition()
    if not L.state then return 0, 0 end
    return centreFor(defaultAnchor(L.state.mode))
end

-- A mover's centre (x, y, from UIParent's centre) moves the baseline: kept
-- while dragging (save = false), saved for the role's mode (save = true).
-- With save = nil, it re-places from the role's own saves: that's what
-- every other caller means by "put it where it belongs".
function Layout.SetPosition(x, y, save)
    if not L.grid then return false end
    Layout.EndPreview()   -- a drag moves the real grid (insecure frames: fine in combat)
    if save == nil then
        if InCombatLockdown() then return false end
        L.live = nil
        place()
        return true
    end
    if not L.state then return false end
    local cx, cy = centreFor(L.state.ax, L.state.ay)
    local ax, ay = L.state.ax + (x - cx), L.state.ay + (y - cy)
    if save then
        L.live = nil
        local prof = profile(GRF.role)
        if prof then
            if type(prof.layoutPos) ~= "table" then prof.layoutPos = {} end
            prof.layoutPos[L.state.mode] = { x = ax, y = ay }
        end
    else
        L.live = { ax, ay }
    end
    -- The save above is plain Lua, so a drag that combat interrupts keeps its
    -- spot: the lockdown is already on inside PLAYER_REGEN_DISABLED (#78 F2).
    -- The grid is placed from the save, and announced, once combat ends.
    if InCombatLockdown() then
        if save then GRF.WhenOutOfCombat("layout", Layout.Refresh, false) end
        return false
    end
    place()
    if save and GRF.Announce then GRF.Announce() end
    return true
end

-- Reset: the layout's own save goes; pos and petPos stay set aside.
function Layout.ForgetPosition(prof)
    prof.layoutPos = nil
    L.live = nil
end

-- The pets follow the grid: no mover of their own.
function Layout.PetsMovable() return false end

function Layout.Rect()
    local s = L.state
    if not s then return nil end
    return s.l, s.b, s.w, s.h
end

-- What other addons read (GlassUnitFrames' link): a fresh table, or nil
-- before the build. UIParent units from its bottom-left.
function Layout.State()
    local s = L.state
    if not (s and GRF.role and L.settled) then return nil end   -- nothing before UIParent's real size
    return { role = GRF.role, l = s.l, b = s.b, w = s.w, h = s.h, top = s.top, base = s.base, mode = s.mode }
end

-- Every tile click-casting and the indicators reach: grid, raid pets, party pets.
function Layout.AllChildren()
    local all = {}
    for _, list in ipairs({ L.cells, L.petCells, L.partyPets }) do
        for _, c in ipairs(list) do all[#all + 1] = c end
    end
    return all
end

--------------------------------------------------------------------------------
-- The tier preview: raids of 10, 20 and 40 can't be gathered on the beta.
-- Insecure glass cells at the tier's geometry, pets included (the reserved
-- column too), shown in place of the real grid (alpha 0, untouched) and
-- announced as the layout, so GlassUnitFrames, and through it
-- GlassActionBars, follow. Out of combat only. It ends on its button, as
-- combat starts (before the lockdown) and on any real roster change, and the
-- real state is announced again.
--------------------------------------------------------------------------------

Layout.PREVIEWS = { [10] = 3, [20] = 6, [40] = 12 }   -- members, and the pets shown with them
-- Names of every length, so the 80-wide cells show the client shortening them.
-- Made up: this list ships, so no real character's name (#86).
Layout.PREVIEW_NAMES = { "Aldric", "Brenna", "Corvanthe", "Isoldemarwynn", "Elwyn", "Thandrel", "Galathremundo",
    "Orm", "Seraphielle", "Ivo" }
local mocks, mockPets = {}, {}

local function mock(list, i, w, h, label)
    local f = list[i]
    if not f then
        local Glass = GRF.Glass
        f = CreateFrame("Frame", nil, L.previewFrame)
        Glass.Apply(f, "small")
        local inset = Glass.Inset("small")
        f.label = Glass.Font(f, 10, "CENTER")
        f.label:SetPoint("LEFT", f, "LEFT", inset + 3, 0)
        f.label:SetPoint("RIGHT", f, "RIGHT", -inset - 3, 0)
        list[i] = f
    end
    f:SetSize(w, h)
    local Glass = GRF.Glass
    local font = Glass.FONTS[Glass.fontKey] or Glass.FONTS.arial
    f.label:SetFont(font.file, GRF.Frames.NameSize(h) + font.bump, "")
    f.label:SetText(label)
    f:Show()
    return f
end

local function hideFrom(list, first)
    for i = first, #list do list[i]:Hide() end
end

local function realAlpha(a)
    for _, f in ipairs({ L.grid, L.pets, L.holder }) do f:SetAlpha(a) end
end

-- n = 10, 20 or 40. Out of combat. Returns false when it can't show.
function Layout.Preview(n)
    local petCount = Layout.PREVIEWS[n]
    if not (petCount and L.grid) or InCombatLockdown() then return false end
    if not L.previewFrame then L.previewFrame = CreateFrame("Frame", "GlassRaidFramesPreview", UIParent) end
    L.preview = n
    local columns = math.ceil(n / Layout.PER_GROUP)
    local cw, ch = Layout.CellSize(columns)
    local m = { set = Layout.COLUMNS, n = n, columns = columns, pets = petsOn() and petCount or 0, cellW = cw, cellH = ch }
    local s = geometry(m)
    local names = Layout.PREVIEW_NAMES
    for i = 1, n do
        local f = mock(mocks, i, cw, ch, names[(i - 1) % #names + 1])
        local col, row = math.floor((i - 1) / 5), (i - 1) % 5
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", s.gridL + col * (cw + Layout.GAP), s.top - row * (ch + Layout.GAP))
    end
    hideFrom(mocks, n + 1)
    for j = 1, m.pets do
        local f = mock(mockPets, j, Layout.PET_W, Layout.PET_H, "Pet " .. j)
        local col, row = math.floor((j - 1) / Layout.PETS_PER_COLUMN), (j - 1) % Layout.PETS_PER_COLUMN
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", s.gridL + s.gridW + Layout.GAP + col * (Layout.PET_W + Layout.GAP),
            s.top - row * (Layout.PET_H + Layout.PET_GAP))
    end
    hideFrom(mockPets, m.pets + 1)
    realAlpha(0)
    L.previewFrame:Show()
    setState(s)
    if GRF.Announce then GRF.Announce() end
    return true
end

-- Back to the real grid, which never moved: its state is announced again.
-- Safe as combat starts: the mocks are insecure and SetAlpha isn't protected,
-- so the lockdown (already on inside PLAYER_REGEN_DISABLED) doesn't matter.
-- The mocks gone and the real grid shown, without announcing.
function Layout.ClearPreview()
    if not L.preview then return false end
    L.preview = nil
    L.previewFrame:Hide()
    realAlpha(1)
    return true
end

function Layout.EndPreview()
    if not Layout.ClearPreview() then return false end
    setState(geometry())
    if GRF.Announce then GRF.Announce() end
    return true
end

function Layout.Previewing() return L.preview end

local INSTALLED = { "Build", "ApplySize", "ApplyPets", "SetShowSolo", "PositionOf", "DefaultPosition",
    "SetPosition", "Rect", "AllChildren", "TileSize", "Size", "PetsMovable", "ForgetPosition" }

-- At ADDON_LOADED, before the build, when the layout is on.
function Layout.Install()
    for _, k in ipairs(INSTALLED) do Header[k] = Layout[k] end
    Header.DEFAULT_W, Header.DEFAULT_H = Layout.CELL_W, Layout.CELL_H
    GRF.Frames.NAME_RATIO = 15 / Layout.CELL_H   -- names of 15 at 60
    Header.children, Header.petChildren = L.cells, L.petCells
end

--------------------------------------------------------------------------------
-- Triggers: the roster, pets, the screen. One refresh a frame, after the
-- headers' own updates; in combat it waits for the queue.
--------------------------------------------------------------------------------

local scheduled = false
local SCREEN = { UI_SCALE_CHANGED = true, DISPLAY_SIZE_CHANGED = true }
local function schedule(_, event)
    if not (GRF.layoutOn and L.grid) then return end
    Layout.EndPreview()   -- a real change ends the preview
    if SCREEN[event] then
        L.snapNext, L.from = true, nil   -- a new screen size is placed, not glided to
    elseif not InCombatLockdown() and L.placed and not L.from then
        -- Where the visuals are, before the headers' own update moves the
        -- tiles (this frame registered first). Out of combat only.
        L.from = capture()
    end
    if scheduled then return end
    scheduled = true
    C_Timer.After(0, function()
        scheduled = false
        GRF.WhenOutOfCombat("layout", Layout.Refresh, false)
    end)
end
local watcher = CreateFrame("Frame")
watcher:SetScript("OnEvent", schedule)
API.RegisterEvents(watcher, { "GROUP_ROSTER_UPDATE", "UNIT_PET", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" })
-- UIParent has its real size by PLAYER_LOGIN; at ADDON_LOADED, where the
-- frames are built, it's still 1365x768 before the UI scale (measured on
-- 70450, FOREVER-PROBE item 16). The first placement and announcement wait
-- for it, and snap.
-- A loading screen (login or a zone change) holds the glide until it lifts.
local login = CreateFrame("Frame")
login:SetScript("OnEvent", function(_, event)
    if event == "LOADING_SCREEN_ENABLED" then
        L.lifted, L.placed, L.from = false, false, nil
    elseif event == "LOADING_SCREEN_DISABLED" then
        L.lifted = true
    else
        L.settled = true
        if GRF.layoutOn then GRF.WhenOutOfCombat("layout", Layout.Refresh, false) end
    end
end)
API.RegisterEvents(login, { "PLAYER_LOGIN", "LOADING_SCREEN_ENABLED", "LOADING_SCREEN_DISABLED" })

-- Combat (the lockdown is already on here; nothing below is protected): the
-- preview ends, and a capture waiting for a refresh is stale by the time it
-- runs.
local combat = CreateFrame("Frame")
combat:SetScript("OnEvent", function()
    L.from = nil
    -- Combat starts with every visual on its click target (Codex P2 on #74).
    Layout.Snap()
    if GRF.layoutOn then Layout.EndPreview() end
end)
API.RegisterEvents(combat, { "PLAYER_REGEN_DISABLED" })
-- GlassActionBars' side bars moved (out of combat, only on a change).
-- Applied idempotently: the refresh reads EdgeState again.
local reg = rawget(_G, "EventRegistry")
if type(reg) == "table" and type(reg.RegisterCallback) == "function" then
    pcall(reg.RegisterCallback, reg, "GlassActionBars.EdgesChanged", schedule, Layout)
end

Layout._test = { L = L, geometry = geometry, watcher = watcher, applySet = applySet, glider = glider,
    arrange = arrange, gliding = function() return gliding end, capture = capture, glideFrom = glideFrom, mocks = mocks,
    mockPets = mockPets, combat = combat, login = login }
