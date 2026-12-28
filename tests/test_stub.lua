-- The harness's own model of the client, checked so the tests that lean on
-- it mean something: protected methods and secure APIs refused to insecure
-- code in combat, addon handlers running insecurely whoever fires them,
-- secrets by execution context, the combat order, and names in two parts.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

-- The lockdown is on inside a PLAYER_REGEN_DISABLED handler and off inside
-- PLAYER_REGEN_ENABLED's (the client's order).
local seen = {}
local watcher = CreateFrame("Frame")
watcher:RegisterEvent("PLAYER_REGEN_DISABLED")
watcher:RegisterEvent("PLAYER_REGEN_ENABLED")
watcher:SetScript("OnEvent", function(_, event) seen[event] = InCombatLockdown() end)
WoW.enterCombat()
eq(seen.PLAYER_REGEN_DISABLED, true, "the lockdown is on when PLAYER_REGEN_DISABLED arrives")
WoW.leaveCombat()
eq(seen.PLAYER_REGEN_ENABLED, false, "and off when PLAYER_REGEN_ENABLED does")

-- Every protected method: refused to insecure code on a protected frame in
-- combat, applied otherwise, and applied for the client's own code.
local secure = CreateFrame("Button", "StubSecure", UIParent, "SecureFrameTemplate")
-- A Button, not a Frame: RegisterForClicks, Enable, Disable and SetEnabled are
-- Button methods, and the kit reads a method only on the types the build gives
-- it (WowTestKit #128). It isn't protected, as a plain frame isn't.
local plainFrame = CreateFrame("Button", "StubPlain", UIParent)
-- Movable, or StartMoving errors, as on the client (the kit's, WowTestKit #89).
secure:SetMovable(true); plainFrame:SetMovable(true)
local ARGS = { SetPoint = { "CENTER", UIParent, "CENTER", 0, 0 }, SetAllPoints = { UIParent }, ClearPoint = { "CENTER" },
    SetWidth = { 10 }, SetHeight = { 10 }, SetSize = { 10, 10 }, SetScale = { 2 }, SetFrameStrata = { "HIGH" },
    SetFrameLevel = { 5 }, SetFixedFrameStrata = { true }, SetFixedFrameLevel = { true }, SetToplevel = { true },
    SetHitRectInsets = { 1, 1, 1, 1 }, SetClampedToScreen = { true }, EnableMouse = { true }, EnableMouseWheel = { true },
    EnableKeyboard = { true }, SetID = { 3 }, RegisterForClicks = { "AnyUp" }, SetEnabled = { true },
    ClearAttribute = { "x" }, SetParent = { UIParent }, SetShown = { true } }
for _, name in ipairs(WoW.PROTECTED_METHODS) do
    local args = ARGS[name] or {}
    WoW.combat, WoW.blocked = true, {}
    secure[name](secure, unpack(args))
    eq(WoW.blocked[1], "StubSecure:" .. name, name .. ": an insecure call on a protected frame in combat is recorded")
    WoW.blocked = {}
    plainFrame[name](plainFrame, unpack(args))
    eq(#WoW.blocked, 0, name .. ": a plain frame is fine in combat")
    WoW.secureCode = true
    secure[name](secure, unpack(args))
    WoW.secureCode = false
    eq(#WoW.blocked, 0, name .. ": the client's own code is fine in combat")
    WoW.combat = false
    secure[name](secure, unpack(args))
    eq(#WoW.blocked, 0, name .. ": and out of combat")
end
-- The measured exception: SetAttribute does nothing in combat.
WoW.combat, WoW.blocked = true, {}
secure:SetAttribute("type1", "target")
eq(WoW.blocked[1], "StubSecure:SetAttribute", "SetAttribute on a protected frame in combat is recorded")
eq(secure:GetAttribute("type1"), nil, "and not applied")
WoW.combat = false
secure:SetAttribute("type1", "target")
eq(secure:GetAttribute("type1"), "target", "out of combat it applies")
-- A blocked Show leaves the frame as it was.
secure:Hide()
WoW.combat, WoW.blocked = true, {}
secure:Show()
check(not secure:IsShown(), "a blocked Show leaves the frame hidden")
WoW.combat = false
-- Not protected: alpha, and the movers' calls (not flagged in the docs).
WoW.combat, WoW.blocked = true, {}
secure:SetAlpha(0.5); secure:SetMovable(true); secure:RegisterForDrag("LeftButton")
eq(#WoW.blocked, 0, "SetAlpha, SetMovable and RegisterForDrag aren't protected")
WoW.combat = false

-- Secure APIs: refused to insecure code in combat whatever the target frame.
local holder = CreateFrame("Frame")
WoW.combat, WoW.blocked = true, {}
RegisterStateDriver(holder, "visibility", "hide")
RegisterUnitWatch(holder)
SetOverrideBindingClick(holder, true, "7", "StubSecure")
ClearOverrideBindings(holder)
eq(table.concat(WoW.blocked, ","), "SecureStateDriverManager:SetAttribute (RegisterAttributeDriver),RegisterUnitWatch,"
    .. "SetOverrideBindingClick,ClearOverrideBindings",
    "the state-driver, unit-watch and override-binding APIs are refused in combat")
eq(WoW.stateDrivers[holder], nil, "and the driver isn't installed")
eq(WoW.unitWatch[holder], nil, "nor the unit watch")
eq(WoW.overrideBindings["7"], nil, "nor the binding")
check(holder:IsShown(), "and the frame keeps its visibility")
WoW.secureCode, WoW.blocked = true, {}
RegisterStateDriver(holder, "visibility", "hide")
SetOverrideBindingClick(holder, true, "7", "StubSecure")
WoW.secureCode = false
eq(#WoW.blocked, 0, "the client's own secure code may call them in combat")
eq(WoW.stateDrivers[holder]["state-visibility"], "hide", "and the driver is installed")
check(not holder:IsShown(), "and applied")
eq(WoW.overrideBindings["7"].name, "StubSecure", "the binding too")
WoW.combat = false
-- The SecureHandler API sets an attribute on a protected frame of Blizzard's:
-- refused to insecure code in combat.
local header = CreateFrame("Frame", nil, UIParent, "SecureHandlerBaseTemplate")
local CLICKS = "self:SetBindingClick(true, 'F9', 'StubSecure')"
WoW.combat, WoW.blocked = true, {}
SecureHandlerWrapScript(secure, "OnEnter", header, CLICKS)
SecureHandlerExecute(header, CLICKS)
eq(#WoW.blocked, 2, "SecureHandlerWrapScript and SecureHandlerExecute are refused in combat, and recorded")
WoW.enter(secure)
eq(WoW.overrideBindings.F9, nil, "and neither snippet ran")
WoW.combat = false
SecureHandlerWrapScript(secure, "OnEnter", header, CLICKS)
WoW.enter(secure)
eq(WoW.overrideBindings.F9 and WoW.overrideBindings.F9.owner, secure, "out of combat the wrap runs on a hover")

-- The aura container's call log holds the addon's own calls, not the refreshes
-- the container makes itself inside another method.
local aura = CreateFrame("AuraContainer", nil, UIParent, "CustomAuraContainerTemplate")
aura:AddAuraGroup("g", "HARMFUL", {})
aura:AddAuraSlot("s", "HELPFUL", {})
local refreshes = aura._refreshes
aura:SetAuraGroupFilterString("g", "HARMFUL|RAID")
aura:SetAuraSlotEnabled("s", false)
eq(aura._refreshes, refreshes + 2, "two setters refresh the container")
eq(table.concat(aura._seq, ","), "AddAuraGroup,AddAuraSlot", "and neither refresh is logged as the addon's")
aura:SetUnit("party1")
aura:UpdateAllAuras()
eq(table.concat(aura._seq, ","), "AddAuraGroup,AddAuraSlot,SetUnit,UpdateAllAuras", "the addon's own is")
check(not pcall(aura.SetAuraSlotEnabled, aura, "none", true), "a setter that fails")
aura:UpdateAllAuras()
eq(#aura._seq, 5, "doesn't stop the log")

-- Addon handlers run insecurely, whoever fires them: a hook that touches a
-- protected frame is blocked in combat even when the client's secure code
-- fired it.
local hooked = CreateFrame("Button", "StubHooked", UIParent, "SecureFrameTemplate")
local inHook
hooked:HookScript("OnAttributeChanged", function(self, k)
    if k == "unit" then inHook = WoW.secureCode; secure:SetPoint("CENTER") end
end)
WoW.combat, WoW.blocked = true, {}
WoW.secureCode = true   -- as the client's header code, setting the unit
hooked._attrs.unit = "raid1"
hooked._scripts.OnAttributeChanged(hooked, "unit", "raid1")
WoW.secureCode = false
eq(inHook, false, "the hook ran as insecure code")
eq(WoW.blocked[1], "StubSecure:SetPoint", "and its protected touch was recorded")
WoW.combat = false
-- A SetScript handler too, and an error in it restores the flag.
local thrower = CreateFrame("Frame")
thrower:SetScript("OnEvent", function() error("boom") end)
WoW.secureCode = true
local okT = pcall(thrower._scripts.OnEvent, thrower, "X")
check(not okT and WoW.secureCode == true, "an erroring handler restores the flag")
WoW.secureCode = false

-- Secrets by execution context: the addon gets a secret, the client's own
-- code the plain value (a model: the real client lets its code read them).
WoW.SetUnit("party1", { name = "Karuzo Elegia" })
WoW.SetUnit("party2", { name = "Kaleid" })
WoW.secretFields.name = true
local first, sur = UnitName("party1")
check(issecretvalue(first) and issecretvalue(sur), "UnitName: both parts secret for the addon")
local f2, s2 = UnitName("party2")
check(issecretvalue(f2) and s2 == nil, "a unit without a surname: a secret first name, nil surname")
WoW.secureCode = true
first, sur = UnitName("party1")
WoW.secureCode = false
eq(first .. "|" .. sur, "Karuzo|Elegia", "the client's own code reads the plain parts")
-- Blizzard's GetUnitName (Lua on Forever) throws on a secret surname, as in
-- the client; a secret first name alone passes through.
local okG, got = pcall(GetUnitName, "party1")
check(not okG and tostring(got):find("secret"), "GetUnitName throws on a secret surname (the concatenation)")
okG, got = pcall(GetUnitName, "party2")
check(okG and issecretvalue(got), "and returns the secret first name when there is no surname")
WoW.secretFields.isUnit = true
check(issecretvalue(UnitIsUnit("party1", "target")), "UnitIsUnit can come back secret")
WoW.secretFields.isUnit = nil
WoW.secretFields.name = nil
eq(GetUnitName("party1"), "Karuzo Elegia", "plain: first and surname joined")
eq(GetUnitName("party2"), "Kaleid", "plain, no surname")
eq(select(2, UnitName("party1")), "Elegia", "UnitName's second return is the surname")

-- The header model fires OnHide/OnShow when it hides or shows a child, so a
-- hook on them runs (insecurely).
WoW.reset()
party(1)
local GRF = loadAddon()
local child = childFor("party1")
local hid, hidSecure = 0, nil
child:HookScript("OnHide", function() hid = hid + 1; hidSecure = WoW.secureCode end)
WoW.enterCombat()
WoW.SetUnit("party1", nil)
WoW.layoutHeaders()
eq(hid, 1, "a child hidden by the header fires OnHide")
eq(hidSecure, false, "with the hook running insecurely")
WoW.leaveCombat()

-- The header model's filters (#110), as SecureGroupHeaders.lua applies them:
-- startingIndex skips the units before it, a party counts as group 1, and an
-- attribute change lists the units again, unless _ignore is set.
WoW.reset()
raid(7)
local hd = CreateFrame("Frame", nil, UIParent, "SecureGroupHeaderTemplate")
for k, v in pairs({ template = "SecureUnitButtonTemplate", showRaid = true, showParty = true, showPlayer = true,
    startingIndex = -4 }) do hd:SetAttribute(k, v) end
hd:Show()
local function listed()
    local out = {}
    for i = 1, 5 do out[i] = hd:GetAttribute("child" .. i):GetAttribute("unit") end
    return table.concat(out, ",")
end
eq(listed(), "raid1,raid2,raid3,raid4,raid5", "precreated: the first five")
hd:SetAttribute("startingIndex", 6)
eq(listed(), "raid6,raid7", "startingIndex 6: from the sixth on, at once")
hd:SetAttribute("_ignore", "attributeChanges")
hd:SetAttribute("startingIndex", 1)
hd:SetAttribute("groupFilter", "2")
eq(listed(), "raid6,raid7", "_ignore: nothing is listed again")
hd:SetAttribute("_ignore", nil)
hd:SetAttribute("point", "TOP")
eq(listed(), "raid6,raid7", "group 2's members")
WoW.raid = nil
party(1)
WoW.layoutHeaders()
eq(listed(), "", "a party counts as group 1: none of it in group 2's header")
hd:SetAttribute("groupFilter", "1")
eq(listed(), "player,party1", "and all of it in group 1's")

-- Anchors and drags, as the client keeps them: one "ALL" anchor however often
-- it's set, and a resize ends without moving the frame.
local box = CreateFrame("Frame", nil, UIParent)
box:SetAllPoints(UIParent); box:SetAllPoints(UIParent)
eq(box:GetNumPoints(), 1, "SetAllPoints twice is one anchor")
box:SetMovable(true)
box:StartSizing("BOTTOMRIGHT"); box:StopMovingOrSizing()
check(not box._sizing and box._sizingPoint == nil, "a resize stops")
eq(box._points[1][1], "ALL", "and leaves the anchors as they were")
box:StartMoving(); box:StopMovingOrSizing()
check(not box._moving and box._points[1][1] == "TOPLEFT", "a drag stops where it was left")

done("test_stub")
