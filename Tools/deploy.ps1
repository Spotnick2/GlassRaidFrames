<#
    deploy.ps1 - Copy GlassRaidFrames (and optionally RaidProbe) into the Forever AddOns folder.

    The repo keeps "## Version: @project-version@" for the packager; the deployed
    copy gets "dev". The repo copy is never modified.

    RaidProbe is a ForeverProbe module (#44): -Probe and -ProbeOnly deploy it
    through the ForeverProbe checkout's own deploy.ps1 -Module ($env:FOREVERPROBE,
    else ..\ForeverProbe, #100). That deploys the host first (RaidProbe doesn't
    load without it), refuses a module that doesn't depend on it, lists a
    missing file or fails luac -p (copying nothing, the host included), lints its
    globals, stamps the copied TOC with ## X-FP-Commit and removes files the
    module no longer lists. The probe's sound (Media\dispel.ogg) isn't in its
    TOC, so this script copies the repo's Media\ after that call.

    The glass material is the embedded LibGlass-1.0. The packager fetches it
    into Libs\LibGlass-1.0 (.pkgmeta externals); for a dev copy this script
    hands that job to the LibGlass checkout's own deploy.ps1, which checks the
    checkout, copies only the shipped files and prints its commit.

    Which checkout (#101): LibGlass at its .pkgmeta pin, what the release ships.
    The shared Use-LibAt.ps1 -Pin -KeepSet makes a clean cached copy at the pin
    (References\Tools; wow-dev-tools#79, #131) and prints its commit; with
    -PassThru it returns the path and sets nothing in the session. A variable
    already set wins ($env:LIBGLASS), so Use-LibAt.ps1 -Lib LibGlass -PR <n>
    -Deploy deploys that pull request. If the pin can't be resolved (no network
    for a pin not cached yet), nothing is deployed. -SiblingLibs skips the pin,
    to try local library work: LibGlass is then $env:LIBGLASS, else
    ..\LibGlass, on whatever branch it is.

    Usage:
        pwsh Tools/deploy.ps1               # GlassRaidFrames + its LibGlass, at the pin
        pwsh Tools/deploy.ps1 -SiblingLibs  # ...with ..\LibGlass as it is
        pwsh Tools/deploy.ps1 -Probe        # ...and RaidProbe
        pwsh Tools/deploy.ps1 -ProbeOnly    # just RaidProbe
        pwsh Tools/deploy.ps1 -AddOnsPath "D:\...\_forever_\Interface\AddOns"
#>

param(
    [string]$AddOnsPath = "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns",
    [switch]$Probe,
    [switch]$ProbeOnly,
    [switch]$SiblingLibs
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path $AddOnsPath)) { Write-Error "AddOns path not found: $AddOnsPath"; exit 1 }

$ForeverProbe = if ($env:FOREVERPROBE) { $env:FOREVERPROBE } else { Join-Path (Split-Path -Parent $RepoRoot) "ForeverProbe" }

# The textures that moved into LibGlass (Libs\LibGlass-1.0\Media): a deployed
# Media\ from before the move still holds them.
$LibTextures = @("bar_edge", "bar_fill", "bar_mask", "body_mask", "body_mask_small", "gloss", "grain",
                 "rim5", "rim5_small", "rim_dark5", "rim_dark5_small", "shadow", "shadow_small",
                 "sheen2", "track_fade")

# The commit or tag .pkgmeta pins, which is what the packager will ship. A dev
# checkout elsewhere is legitimate (trying a library change before a pin bump),
# but an in-game check then tests something the release won't carry: say so.
function Test-LibGlassPin([string]$LibGlass) {
    $pin = (Get-Content -LiteralPath (Join-Path $RepoRoot ".pkgmeta")) |
        Where-Object { $_ -match '^\s+(commit|tag):\s*(\S+)\s*$' } | ForEach-Object { $Matches[2] } | Select-Object -First 1
    if (-not $pin) { Write-Host "  (no LibGlass pin found in .pkgmeta)" -ForegroundColor Yellow; return }
    $want = $null; $head = $null; $dirty = $null
    try {
        $want = (git -C $LibGlass rev-parse --verify --quiet "$pin^{commit}" 2>$null)
        $head = (git -C $LibGlass rev-parse HEAD 2>$null)
        $dirty = (git -C $LibGlass status --porcelain 2>$null)
    } catch { }
    if (-not $want -or $want -ne $head -or $dirty) {
        Write-Host "  WARNING: the LibGlass checkout is not at the .pkgmeta pin ($pin)$(if ($dirty) { ', or has uncommitted changes' }):" -ForegroundColor Yellow
        Write-Host "  this deploy tests a library the release won't ship." -ForegroundColor Yellow
    }
}

function Copy-Media([string]$dest) {
    $media = Join-Path $dest "Media"
    New-Item -ItemType Directory -Force -Path $media | Out-Null
    $files = Get-ChildItem -LiteralPath (Join-Path $RepoRoot "Media") -File |
        Where-Object { $_.Extension -in ".tga", ".ogg" }
    foreach ($t in $files) { Copy-Item -LiteralPath $t.FullName -Destination (Join-Path $media $t.Name) -Force }
    Write-Host "  Media\  ($($files.Count) files)"
    foreach ($t in $LibTextures) {
        $stale = Join-Path $media "$t.tga"
        if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force }
    }
}

# LibGlass at its .pkgmeta pin (#101), before its path is read. Use-LibAt.ps1
# -PassThru returns the path (a variable already set is kept and returned as
# it is) and sets nothing, so the caller's session is untouched. LIBGLASS must
# come back from it, or the deploy stops here, never with a silent sibling
# (GlassPanel#199's pattern). Only -SiblingLibs reads the sibling checkout.
function Resolve-LibGlass {
    if ($SiblingLibs) {
        return $(if ($env:LIBGLASS) { $env:LIBGLASS } else { Join-Path (Split-Path -Parent $RepoRoot) "LibGlass" })
    }
    $useLibAt = "C:\Projects\WoW\References\Tools\Use-LibAt.ps1"
    Write-Host "LibGlass at its .pkgmeta pin (-SiblingLibs for the sibling checkout):" -ForegroundColor Cyan
    $libs = $null
    try {
        $global:LASTEXITCODE = 0
        $libs = & $useLibAt -Repo $RepoRoot -Pin -KeepSet -PassThru |
            Where-Object { $_ -is [Collections.IDictionary] } | Select-Object -Last 1
        if ($LASTEXITCODE -ne 0) { $libs = $null }
    } catch {
        Write-Host $_.Exception.Message -ForegroundColor Red
    }
    if (-not ($libs -and $libs["LIBGLASS"])) {
        Write-Error "LibGlass's pin could not be resolved by $useLibAt; nothing was deployed (-SiblingLibs deploys the sibling checkout)"
        exit 1
    }
    return $libs["LIBGLASS"]
}

function Deploy-Addon {
    $dest = Join-Path $AddOnsPath "GlassRaidFrames"
    $LibGlass = Resolve-LibGlass
    if ($env:LIBGLASS -and -not $SiblingLibs) {
        Write-Host "  LibGlass kept from `$env:LIBGLASS = $LibGlass (a variable already set wins over the pin)" -ForegroundColor Yellow
    }
    if (-not (Test-Path -LiteralPath (Join-Path $LibGlass "Tools\deploy.ps1"))) {
        Write-Error "LibGlass checkout not found at $LibGlass (clone github.com/Spotnick2/LibGlass there, or set `$env:LIBGLASS)"
        exit 1
    }
    Test-LibGlassPin $LibGlass
    # The library first: its deploy checks the checkout and may refuse, and a
    # refusal must leave the deployed addon as it was (a new TOC naming a
    # library that never arrived loads no frames at all).
    & pwsh -NoProfile -File (Join-Path $LibGlass "Tools\deploy.ps1") -Addon GlassRaidFrames -AddOnsPath $AddOnsPath
    if ($LASTEXITCODE -ne 0) { Write-Error "LibGlass deploy refused; GlassRaidFrames was not touched"; exit 1 }
    Write-Host "Deploying GlassRaidFrames -> $dest" -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $files = @("GlassRaidFrames.toc") + (Get-ChildItem -LiteralPath $RepoRoot -File | Where-Object { $_.Extension -in ".lua", ".xml" } | Select-Object -ExpandProperty Name)
    foreach ($f in $files) {
        $src = Join-Path $RepoRoot $f
        if ($f -like "*.toc") {
            (Get-Content -LiteralPath $src -Raw) -replace '## Version: @project-version@', '## Version: dev' |
                Set-Content -LiteralPath (Join-Path $dest $f) -NoNewline
        } else {
            Copy-Item -LiteralPath $src -Destination (Join-Path $dest $f) -Force
        }
        Write-Host "  $f"
    }
    # A Lua file removed from the repo must not linger where the client finds it.
    Get-ChildItem -LiteralPath $dest -File | Where-Object { $files -notcontains $_.Name } | ForEach-Object {
        Write-Host "  removing stale $($_.Name)" -ForegroundColor DarkYellow
        Remove-Item -LiteralPath $_.FullName -Force
    }
    Copy-Media $dest
}

function Deploy-Probe {
    $hostDeploy = Join-Path $ForeverProbe "Tools\deploy.ps1"
    if (-not (Test-Path -LiteralPath $hostDeploy)) {
        Write-Error "ForeverProbe checkout not found at $ForeverProbe (clone github.com/Spotnick2/ForeverProbe there, or set `$env:FOREVERPROBE)"
        exit 1
    }
    # A checkout from before ForeverProbe#47 has no -Module: PowerShell would put
    # the argument in $args, deploy only the host and exit 0 (GlassPanel#191).
    if (-not (Get-Command -Name $hostDeploy).Parameters.ContainsKey("Module")) {
        Write-Error "ForeverProbe at $ForeverProbe has no deploy.ps1 -Module (ForeverProbe#47): update that checkout"
        exit 1
    }
    & pwsh -NoProfile -File $hostDeploy -AddOnsPath $AddOnsPath -Module (Join-Path $RepoRoot "Tools\RaidProbe")
    if ($LASTEXITCODE -ne 0) { Write-Error "probe deploy refused (RaidProbe)"; exit 1 }
    # After -Module, never before: it removes the files the TOC doesn't list.
    Copy-Media (Join-Path $AddOnsPath "RaidProbe")
}

if (-not $ProbeOnly) { Deploy-Addon }
if ($Probe -or $ProbeOnly) { Deploy-Probe }

Write-Host ""
Write-Host "Changed or new files, a brand-new addon folder included: /reload is enough (ForeverProbe guide, section 7)." -ForegroundColor Yellow
Write-Host "In game:  /reload, then /grf help   (probe: /fp raid, its lines in /fp)" -ForegroundColor Green
