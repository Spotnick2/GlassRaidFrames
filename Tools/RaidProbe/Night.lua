-- RaidProbe, a raid night on its own: nothing to press. While you raid, it
-- records what the guided procedures would ask for, each time it happens by
-- itself:
--   #110, FOREVER-PROBE item 19: each column is a raid group, after every
--         roster change out of combat; someone moved to an empty group in
--         combat (on screen, over nobody);
--   #112, item 20: each ready check, GetReadyCheckStatus's answers (secret
--         inside an instance?) against the icons the tiles show, and that
--         they go 10 s after the end;
--   #78, item 18.3: names and identity once in combat, in a raid of 10+ in
--         an instance; 18.4: the reflow counter, from the first raid of 6+;
--         after each fight, the frame rate and what Glass Raid Frames
--         recorded as failed or blocked.
-- At most MAX_SHOTS screenshots a session (each plays the shutter).
-- /fp raid night: the session's summary; /fp raid night off: stop for the
-- session. A summary per session is kept in RaidProbeDB.night[session], so
-- the log's cap can't lose it; the lines are in the log, "night:".
-- The same module as RaidProbe.lua. Everything runs under pcall: a probe
-- failure must never cost the raid anything.

local _, NS = ...
local Probe = ForeverProbe:Module("RaidProbe", { api = 1, cmd = "raid" })

local function say(msg) Probe:Say("night: " .. tostring(msg)) end
local function show(v) return Probe.Show(v, true) end

local issecret = rawget(_G, "issecretvalue")
local function secret(v) return issecret ~= nil and issecret(v) == true end
local function addon() return rawget(_G, "GlassRaidFrames") end
local function api(name) local f = rawget(_G, name) return type(f) == "function" and f or nil end

local LP = NS._layout or {}
local AU = NS._test and NS._test.audit or {}

local MAX_SHOTS, MAX_READY, MAX_REASONS = 8, 80, 8   -- 17 ready checks, 3 to 4 lines each (the second night)

local N = { on = true, shots = 0, sig = nil, dirty = false, timer = false, newSeen = {},
    identity = false, shotKinds = {} }

local function members() local f = api("GetNumGroupMembers") return f and (f() or 0) or 0 end
local function bigRaid(n) return IsInRaid() == true and members() > (n or 5) end
local function instance()
    local f = api("IsInInstance")
    if not f then return false, "?" end
    local ok, inside, kind = pcall(f)
    return ok and inside == true, ok and tostring(kind) or "?"
end
local function fps()
    local f = api("GetFramerate")
    local ok, v = pcall(f or error)
    return ok and type(v) == "number" and string.format("%.0f", v) or "?"
end

-- This session's summary, saved.
local function rec()
    if type(RaidProbeDB) ~= "table" then return nil end
    RaidProbeDB.night = type(RaidProbeDB.night) == "table" and RaidProbeDB.night or {}
    local s = RaidProbeDB.sessions or 0
    local r = RaidProbeDB.night[s]
    if type(r) ~= "table" then
        r = { columns = { runs = 0, pass = 0, fails = {} }, joins = { runs = 0, pass = 0, fails = {} }, ready = {} }
        RaidProbeDB.night[s] = r
    end
    return r
end

local function note(t, ok, why)
    t.runs = t.runs + 1
    if ok then t.pass = t.pass + 1 elseif #t.fails < MAX_REASONS then t.fails[#t.fails + 1] = tostring(why) end
end

local function shot(kind, label)
    if N.shotKinds[kind] or N.shots >= MAX_SHOTS or type(Probe.Screenshot) ~= "function" then return end
    N.shotKinds[kind], N.shots = true, N.shots + 1
    pcall(Probe.Screenshot, Probe, "night: " .. label)
end

-- The raid's groups as one string (raid index order), and the set of groups in use.
local function groups()
    local parts, used = {}, {}
    local f = api("GetRaidRosterInfo")
    if not (f and IsInRaid()) then return "", used end
    for i = 1, members() do
        local ok, _, _, sub = pcall(f, i)
        sub = ok and type(sub) == "number" and sub or 0
        parts[#parts + 1] = tostring(sub)
        if sub >= 1 then used[sub] = true end
    end
    return table.concat(parts, ","), used
end

local function layoutOn() local G = addon() return G ~= nil and G.layoutOn == true end

--------------------------------------------------------------------------------
-- #110: the columns out of combat, after each roster change that moved anyone
-- and after every fight, and a group filled in combat.
--------------------------------------------------------------------------------

local function columns(force)
    if not (N.on and LP.groupsCheck and layoutOn() and bigRaid()) or InCombatLockdown() then return end
    local sig = groups()
    if sig == N.sig and not force then return end
    N.sig = sig
    local ok, why = LP.groupsCheck({ combat = false })()
    say(string.format("columns: %s (%d members, groups %s, fps %s)%s", ok and "PASS" or "FAIL", members(), sig, fps(),
        ok and "" or (": " .. tostring(why))))
    local r = rec()
    if r then note(r.columns, ok, why) end
    shot("columns", "columns out of combat")
    if not ok then shot("columnsFail", "columns FAIL") end
end

local function joined()
    if not (N.on and LP.groupsCheck and layoutOn() and bigRaid()) or not InCombatLockdown() then return end
    local before = LP.G and LP.G.groupsBefore
    if not before then return end
    local _, used = groups()
    local new = {}
    for k in pairs(used) do
        if not before[k] and not N.newSeen[k] then N.newSeen[k] = true; new[#new + 1] = k end
    end
    if #new == 0 then return end
    local ok, why = LP.groupsCheck({ combat = true, joined = true })()
    say(string.format("joined in combat: group %s: %s%s", table.concat(new, ","), ok and "PASS" or "FAIL",
        ok and "" or (": " .. tostring(why))))
    local r = rec()
    if r then note(r.joins, ok, why) end
    shot("joined", "a group filled in combat")
end

local function flush()
    N.timer = false
    if not N.dirty then return end
    if InCombatLockdown() then
        N.dirty = false
        pcall(joined)
        return
    end
    N.dirty = false
    local ok, err = pcall(columns, false)
    if not ok then say("columns: probe error " .. tostring(err)) end
end

local function soon(delay)
    N.dirty = true
    if N.timer then return end
    N.timer = true
    C_Timer.After(delay, flush)
end

--------------------------------------------------------------------------------
-- #112: each ready check event, the client's answers against the tiles.
--------------------------------------------------------------------------------

local function units()
    local list = {}
    if IsInRaid() then
        for i = 1, members() do list[#list + 1] = "raid" .. i end
    else
        list[1] = "player"
        for i = 1, 4 do if UnitExists("party" .. i) then list[#list + 1] = "party" .. i end end
    end
    return list
end

local READY_ATLAS = { ready = "UI-LFG-ReadyMark-Raid", notready = "UI-LFG-DeclineMark-Raid",
    waiting = "UI-LFG-PendingMark-Raid" }   -- Frames.READY_ATLAS, kept apart so the probe checks it

-- The round: its number, and the last plain answer seen per person (GUID),
-- the expectation for each tile once the client stops answering at the end.
local R = { round = 0, ended = false, last = {} }

local function guidOf(u)
    local ok, g = pcall(UnitGUID, u)
    return ok and not secret(g) and g or nil
end

-- Every unit's answer now: the counts, and the plain answers kept by GUID.
local function readAnswers(list)
    local status = api("GetReadyCheckStatus")
    local answers, secrets, threw = {}, 0, 0
    for _, u in ipairs(list) do
        local ok, v = pcall(status or error, u)
        if not ok then threw = threw + 1
        elseif secret(v) then
            secrets = secrets + 1
            local g = guidOf(u)
            if g then R.last[g] = nil end   -- Glass Raid Frames keeps no answer for it either
        else
            local k = tostring(v); answers[k] = (answers[k] or 0) + 1
            local g = v ~= nil and guidOf(u)
            if g then R.last[g] = v end
        end
    end
    return answers, secrets, threw, status ~= nil
end

local function list2text(t)
    local out = {}
    for k, n in pairs(t) do out[#out + 1] = k .. "=" .. n end
    table.sort(out)
    return #out > 0 and table.concat(out, " ") or "none"
end

-- What a player's tile should show: the client's answer while it gives one;
-- after the end the last answer seen, "waiting" as not ready; nothing once
-- the icons' time is up. A secret answer during the check: nothing (#112).
-- false: unknown (the read threw).
local function expected(u, none)
    if none then return nil end
    local ok, v = pcall(api("GetReadyCheckStatus") or error, u)
    if not ok then return false end
    if secret(v) then
        if not R.ended then return nil end
        v = nil   -- after the end the tile shows what was kept
    end
    if v == nil and R.ended then
        local g = guidOf(u)
        v = g and R.last[g]
        if v == "waiting" then v = "notready" end
    end
    return v and READY_ATLAS[v]
end

-- Keeps a line in the session's summary. An answer replaces the one before
-- it (38 answers filled the saved lines before the end was read, the first
-- night). Room is kept at the end for a check's finish and its cleanup
-- sample after it: a line goes in only with that many slots left after it
-- (RESERVE, 2 for any other line). Once full, lines are counted, not lost unseen.
local RESERVE = { cleanup = 0, finished = 1 }

local function keep(kind, line)
    local r = rec()
    if not r then return end
    if kind == "answer" then r.readyLast = line return end
    local function add(l, reserve)
        if #r.ready < MAX_READY - reserve then r.ready[#r.ready + 1] = l
        else r.readyDropped = (r.readyDropped or 0) + 1 end
    end
    if r.readyLast then add(r.readyLast, 2); r.readyLast = nil end
    add(line, RESERVE[kind] or 2)
end

-- opts.atEvent: the answers read in the event's own handler; opts.none: no
-- icon expected; opts.round: the check it belongs to. If a new one started
-- meanwhile, the tiles show the new one: only what was read at the event is kept.
local function readyReport(what, opts)
    opts = opts or {}
    if not N.on then return end
    local slot = what == "answer" and "answer" or what == "finished" and "finished" or opts.none and "cleanup" or "line"
    if opts.round and opts.round ~= R.round then
        if opts.atEvent then
            local line = "ready " .. what .. ": a new check started before the sample | at the event: " .. opts.atEvent
            say(line)
            keep(slot, line)
        else
            say("ready " .. what .. ": skipped, a new check started")
        end
        return
    end
    local inside, kind = instance()
    local list = units()
    local answers, secrets, threw, hasStatus = readAnswers(list)
    -- Each player's tile against that player's answer, not only the counts.
    local icons, atlases, wrong, wrongs = 0, {}, 0, {}
    local G = addon()
    local okC, children = pcall(function() return G.Header.AllChildren() end)
    for _, c in ipairs(okC and children or {}) do
        local i = c.readyIcon
        if i and c:IsVisible() then
            local shown
            if i:IsShown() then
                icons = icons + 1
                local okA, a = pcall(i.GetAtlas, i)
                shown = okA and tostring(a) or "?"
                atlases[shown] = (atlases[shown] or 0) + 1
            end
            local okU, u = pcall(c.GetAttribute, c, "unit")
            if okU and type(u) == "string" and not c.isPet then
                local want = expected(u, opts.none)
                if want ~= false and want ~= shown then
                    wrong = wrong + 1
                    if #wrongs < 3 then wrongs[#wrongs + 1] = u .. " " .. tostring(shown) .. " not " .. tostring(want) end
                end
            end
        end
    end
    local line = string.format("ready %s: instance=%s (%s) combat=%s units=%d | answers %s%s | secret=%d threw=%d%s | "
        .. "tile icons shown=%d (%s) | per tile: %s", what, show(inside), kind, show(InCombatLockdown()), #list,
        list2text(answers), opts.atEvent and (" (at the event: " .. opts.atEvent .. ")") or "", secrets, threw,
        hasStatus and "" or " (no GetReadyCheckStatus)", icons, list2text(atlases),
        wrong == 0 and "all match" or (wrong .. " wrong: " .. table.concat(wrongs, ", ")))
    say(line)
    keep(slot, line)
end

local function readyEvent(event, preempted)
    local inside = instance()
    local where = inside and "in an instance" or "outside"
    if event == "READY_CHECK" then
        R.round, R.ended, R.last = R.round + 1, false, {}
        local round = R.round
        C_Timer.After(0.2, function() pcall(readyReport, "started", { round = round }) end)
        C_Timer.After(3, function()
            if N.on then shot("ready " .. where, "ready check waiting, " .. where) end
        end)
    elseif event == "READY_CHECK_CONFIRM" or event == "READY_CHECK_FINISHED" then
        -- What the client answers in the event itself: 0.2 s later the check
        -- may have ended.
        local atEvent = list2text((readAnswers(units())))
        local what = event == "READY_CHECK_CONFIRM" and "answer" or "finished"
        if what == "finished" then
            R.ended = true
            atEvent = atEvent .. ", preempted=" .. show(preempted)   -- a new check replaced it
        end
        local round = R.round
        C_Timer.After(0.2, function() pcall(readyReport, what, { atEvent = atEvent, round = round }) end)
        if what == "finished" then
            C_Timer.After(1, function()
                if N.on then shot("ready end " .. where, "ready check ended, " .. where) end
            end)
            -- Glass Raid Frames keeps the icons READY_STAY (10) s, then clears them.
            C_Timer.After(11, function()
                pcall(readyReport, "11 s after the end (no icon expected)", { none = true, round = round })
            end)
        end
    end
end

--------------------------------------------------------------------------------
-- #78: identity once in combat (18.3), the reflow counter (18.4), and after
-- each fight what Glass Raid Frames recorded.
--------------------------------------------------------------------------------

local function failuresText()
    local G = addon()
    if not G then return "Glass Raid Frames not loaded" end
    local blocked, failed = {}, {}
    for fn, n in pairs(type(G.blocked) == "table" and G.blocked or {}) do blocked[#blocked + 1] = tostring(fn) .. "=" .. tostring(n) end
    for k in pairs(type(G.paintFailures) == "table" and G.paintFailures or {}) do failed[#failed + 1] = tostring(k) end
    table.sort(blocked); table.sort(failed)
    return string.format("blocked [%s] failures [%s]", table.concat(blocked, ", "), table.concat(failed, ", ")), blocked, failed
end

local function identityOnce()
    if N.identity or not N.on or not AU.identityReport or not bigRaid(9) then return end
    local inside = instance()
    if not inside then return end
    N.identity = true
    C_Timer.After(3, function()
        if not InCombatLockdown() then N.identity = false return end   -- too short a fight: the next one
        local ok, pass, why = pcall(AU.identityReport)
        say("identity in combat: " .. (ok and (pass and "PASS" or ("FAIL: " .. tostring(why))) or ("probe error " .. tostring(pass))))
        local r = rec()
        if r then r.identity = ok and AU.A and AU.A.identity or { error = tostring(pass) } end
        shot("names", "names in combat")
    end)
end

local function reflowsOn()
    if not N.on or not AU.toggleReflows or not AU.reflows or AU.reflows() or not bigRaid() then return end
    pcall(AU.toggleReflows)
end

local function afterFight()
    if not bigRaid() then return end
    local text = failuresText()
    say(string.format("after the fight: fps %s, %s", fps(), text))
end

local function finish()
    local r = rec()
    if not r then return end
    local text, blocked, failed = failuresText()
    r.blocked, r.failures = blocked, failed
    if AU.A and AU.A.regen then
        local function c(t) return { on = t[true] or 0, off = t[false] or 0 } end
        r.regen = { disabled = c(AU.A.regen.disabled), enabled = c(AU.A.regen.enabled) }
    end
    local f = AU.reflows and AU.reflows()
    if f then
        r.reflows = { rosters = f.rosters, changes = f.changes, same = f.same, changed = f.changed, rebinds = f.rebinds, calls = f.calls }
    end
    r.shots = N.shots
    say("logout: " .. text)
end

--------------------------------------------------------------------------------

local ev = CreateFrame("Frame")
ev:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGOUT" then pcall(finish) return end
    if not N.on then return end
    if event == "GROUP_ROSTER_UPDATE" then
        pcall(reflowsOn)
        soon(InCombatLockdown() and 0.5 or 2)
    elseif event == "PLAYER_REGEN_DISABLED" then
        N.newSeen = {}
        pcall(identityOnce)
    elseif event == "PLAYER_REGEN_ENABLED" then
        -- After Glass Raid Frames' queue has arranged the groups again: after
        -- every fight, the roster moved or not.
        C_Timer.After(2, function()
            pcall(afterFight)
            local ok, err = pcall(columns, true)
            if not ok then say("columns: probe error " .. tostring(err)) end
        end)
    elseif event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(5, function() pcall(reflowsOn); pcall(columns, false) end)
    else
        pcall(readyEvent, event, ...)
    end
end)
Probe:RegisterEvents(ev, { "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    "PLAYER_ENTERING_WORLD", "PLAYER_LOGOUT", "READY_CHECK", "READY_CHECK_CONFIRM", "READY_CHECK_FINISHED" })

Probe:Command("night", function(args)
    args = (args or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if args == "off" then N.on = false say("off for this session (a /reload turns it back on)") return end
    if args == "on" then N.on = true say("on") return end
    local r = rec() or {}
    local c, j = r.columns or { runs = 0, pass = 0, fails = {} }, r.joins or { runs = 0, pass = 0, fails = {} }
    say(string.format("%s: columns %d/%d passed, joined in combat %d/%d, ready check lines %d%s, identity %s, shots %d",
        N.on and "on" or "off", c.pass, c.runs, j.pass, j.runs, #(r.ready or {}),
        r.readyDropped and (" (" .. r.readyDropped .. " not saved: full)") or "", r.identity and "read" or "not yet", N.shots))
    for _, why in ipairs(c.fails) do say("  columns FAIL: " .. why) end
    for _, why in ipairs(j.fails) do say("  joined FAIL: " .. why) end
end, "a raid night, recorded on its own: the summary; 'off' stops it for the session")

-- Seam for tests/test_probe.lua.
NS._night = { N = N, R = R, ev = ev, columns = columns, joined = joined, flush = flush, readyReport = readyReport,
    finish = finish, rec = rec, MAX_READY = MAX_READY }
