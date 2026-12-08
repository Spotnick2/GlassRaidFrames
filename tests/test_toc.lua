-- The manifest, the pinned build and the embedded material.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

-- The kit's: interface 16001, the version token, every listed .lua file
-- exists, every line listed once.
Kit.checkToc(TOC)
local toc = io.open(TOC):read("*a")
check(toc:find("## SavedVariables: GlassRaidFramesDB", 1, true), "saved variables declared")
check(toc:find("## X%-Curse%-Project%-ID: 1788834\r?\n"), "the CurseForge project ID")
check(toc:find("## X%-Wago%-ID: b6XyBPKp\r?\n"), "the Wago project ID (the wago job uploads to it)")
-- Kit.checkToc checks the .lua lines only: our template XML too (the
-- library's XML line comes from the checkout, read by libGlassScripts).
check(io.open("GlassRaidFrames.xml", "r") ~= nil, "TOC file exists: GlassRaidFrames.xml")
-- The embedded material loads before any of our files: Glass.lua calls
-- LibStub("LibGlass-1.0") at file scope.
eq(tocLines()[1], LIBGLASS_XML, "LibGlass-1.0 loads first")
eq(tocFiles()[1], "Compat.lua", "Compat is the first of our own files")

-- Every kind of file the TOC loads is one Tools/deploy.ps1 copies (it once
-- skipped the XML template, and the headers would have had no children).
-- The library's XML line is deployed by LibGlass's own deploy.ps1, which ours calls.
local deploy = io.open("Tools/deploy.ps1"):read("*a")
check(deploy:find("-Addon GlassRaidFrames", 1, true), "deploy.ps1 calls LibGlass's deploy")
for _, line in ipairs(tocLines()) do
    local ext = line ~= LIBGLASS_XML and line:match("(%.%a+)$")
    if ext then check(deploy:find('"' .. ext .. '"', 1, true), "deploy.ps1 copies " .. ext .. " files (" .. line .. ")") end
end
-- The probe goes through ForeverProbe's -Module (#100), which copies only what
-- its TOC lists and removes the rest: the sound it plays is copied after.
local module = deploy:find("-Module (Join-Path $RepoRoot \"Tools\\RaidProbe\")", 1, true)
local media = deploy:find("Copy-Media (Join-Path $AddOnsPath \"RaidProbe\")", 1, true)
check(module and media and media > module, "deploy.ps1 copies the probe's Media after its -Module deploy")

-- Two places that must agree, never derived from each other (porting guide §0).
loadAddon()

-- The XML template's size and Header's default must agree (the template
-- sizes children before Header.ApplySize can).
do
    local xml = io.open("GlassRaidFrames.xml"):read("*a")
    local w, h = xml:match('<Size%s+x="(%d+)"%s+y="(%d+)"')
    local GRFH = GlassRaidFrames.Header
    eq(tonumber(w), GRFH.DEFAULT_W, "GlassRaidFrames.xml width = Header.DEFAULT_W")
    eq(tonumber(h), GRFH.DEFAULT_H, "GlassRaidFrames.xml height = Header.DEFAULT_H")
end

-- The packager replaces its version keyword in every shipped file, so a
-- literal one in Lua would turn into the release tag (AltStable's bug).
for _, f in ipairs(tocFiles()) do
    check(not io.open(f):read("*a"):find("@project-version@", 1, true), "no literal version keyword in " .. f)
end

-- No addon announces the build it was checked on (root CLAUDE.md, "Forever API
-- reference and new client builds"; #96): a dev copy on another build logs in
-- without a word about the build. The chat is read from the whole login
-- sequence loadAddon fires (WoW.reset clears it first), so any login handler
-- counts, once or not (Codex on #102).
do
    WoW.reset()
    WoW.addonVersion = "dev"
    local real = GetBuildInfo
    GetBuildInfo = function() return "1.60.1", "99999", "Sep 23 2026", 16001 end
    loadAddon()
    GetBuildInfo = real
    local said = {}
    for _, line in ipairs(WoW.chat) do
        if line:find("99999", 1, true) or line:lower():find("build", 1, true) then said[#said + 1] = line end
    end
    eq(table.concat(said, " | "), "", "a dev copy on another build says nothing about it at login")
end

-- Every texture the material names ships with the library (Libs\LibGlass-1.0\Media
-- in the package; the checkout's Media/ here). Our Media/ holds only our own sound.
local root = libGlassRoot()
for size, S in pairs(GlassRaidFrames.Glass.SIZES) do
    for _, key in ipairs({ "mask", "rim", "dark", "shadow" }) do
        local f = root .. "/Media/" .. S[key] .. ".tga"
        check(io.open(f, "rb") ~= nil, size .. " texture exists: " .. f)
    end
end
for _, t in ipairs({ "bar_mask", "bar_fill", "gloss", "bar_edge", "grain", "sheen2", "track_fade" }) do
    check(io.open(root .. "/Media/" .. t .. ".tga", "rb") ~= nil, "texture exists: " .. t)
end
-- Glass.MEDIA points into the embedded copy, where the packager puts it.
eq(GlassRaidFrames.Glass.MEDIA, "Interface\\AddOns\\GlassRaidFrames\\Libs\\LibGlass-1.0\\Media\\", "MEDIA is the embedded copy's")

done("test_toc")
