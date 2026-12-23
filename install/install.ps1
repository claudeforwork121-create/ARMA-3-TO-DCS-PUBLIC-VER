<#
.SYNOPSIS
    One-click installer for Operation Long Haul (AI CAS pilot, ISR drone, campaign, DCS bridge).
    Run it by double-clicking "Install Long Haul.bat" next to this file. Safe to run again: it
    only fetches what's missing or newer, and it never touches your Steam Workshop mods.

.DESCRIPTION
    1. Finds Arma 3 in any Steam library (asks for admin rights only if that folder needs them).
    2. Python 3.11 (installs it with winget if missing), the voice packages, the Whisper model.
    3. Piper (text to speech), the pilot's voice (en_US-joe-medium) and the jet's voice warnings (en_US-amy-medium).
    4. The newest bridge_x64.dll (@bridge) and @long_haul mod from the repo's "latest" release.
    5. The bridge's config files (transform.json, weapon_map.json) where the DLL looks for them.
    6. PMC Georgia terrain: unpacks the Georgia map and PMC's support packs (pmc_georgia_*,
       pmc_terrain_data, pmc_terrain_clutter, ags_build / ags_inds / ags_port) from Downloads,
       Desktop, OneDrive or a USB stick into Arma (installs 7-Zip with winget if needed).
       Other PMC maps you may have downloaded are left alone.
    7. Checks which Steam Workshop mods from docs\Arma Preset - *.html are still missing.
    8. Makes launchers (in the repo folder and in a "Long Haul" folder on your Desktop):
         Play Long Haul          Arma with every mod loaded, BattlEye off (needed for @bridge)
         AI Pilot                the voice pilot (hold Caps Lock to talk)
         AI Pilot - drone        buddy nights: your calls task the ISR drone
         Practice (no Arma)      type 9-lines and talk-ons against a simulated Arma
    Log: %LOCALAPPDATA%\LongHaul\install_log.txt

.PARAMETER ArmaDir
    Only if it can't find Arma 3 itself.

.PARAMETER Repo
    GitHub repo whose "latest" release holds bridge-dll-windows.zip and long-haul-mod.zip.

.PARAMETER Offline
    Don't download anything; use only files found on this PC.
#>
param(
    [string]$ArmaDir,
    [string]$Repo = 'claudeforwork121-create/ARMA-3-TO-DCS-PUBLIC-VER',
    [switch]$Offline,
    [switch]$NoPause,      # don't wait for Enter at the end (CI)
    [switch]$SkipModel     # don't pre-download the 500 MB Whisper model (CI)
)
$ErrorActionPreference = 'Continue'   # 'Stop' would turn pip's ordinary stderr output into a crash in Windows PowerShell 5.1
$ProgressPreference = 'SilentlyContinue'      # Invoke-WebRequest is many times faster without the bar
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Root = Split-Path -Parent $PSScriptRoot      # the repo folder
$LH = Join-Path $env:LOCALAPPDATA 'LongHaul'
New-Item -ItemType Directory -Force $LH | Out-Null
try { Start-Transcript -Path (Join-Path $LH 'install_log.txt') -Force | Out-Null } catch {}

$script:step = 0
$script:problems = @()
function Step($m) { $script:step++; Write-Host "`n[$script:step] $m" -ForegroundColor Cyan }
function Ok($m)   { Write-Host "    OK    $m" -ForegroundColor Green }
function Info($m) { Write-Host "          $m" }
function Warn($m) { Write-Host "    TODO  $m" -ForegroundColor Yellow; $script:problems += $m }

# folders searched for files you downloaded yourself
$SearchDirs = @("$env:USERPROFILE\Downloads", "$env:USERPROFILE\Desktop", "$env:OneDrive", "$env:OneDrive\Documents\CLAUDE CONTEXT", $Root) +
    (Get-CimInstance Win32_LogicalDisk -Filter "DriveType=2" -ErrorAction SilentlyContinue | ForEach-Object { "$($_.DeviceID)\" })
$SearchDirs = $SearchDirs | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique
function Find-Local($pattern) {
    foreach ($d in $SearchDirs) {
        $f = Get-ChildItem -Path $d -Filter $pattern -File -Recurse -Depth 2 -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($f) { return $f.FullName }
    }
    return $null
}
function Get-File($url, $dest) {
    if ($Offline) { return $false }
    try {
        Info "downloading $(Split-Path -Leaf $dest) ..."
        Invoke-WebRequest -Uri $url -OutFile "$dest.part" -UseBasicParsing -ErrorAction Stop
        Move-Item "$dest.part" $dest -Force
        return $true
    } catch {
        Remove-Item "$dest.part" -ErrorAction SilentlyContinue
        Info "download failed: $($_.Exception.Message)"
        return $false
    }
}
function Test-Admin { ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }

Write-Host "Operation Long Haul installer" -ForegroundColor Cyan
Write-Host "Repo folder: $Root"

# ------------------------------------------------------------------ 1. Arma 3
Step "Finding Arma 3"
function Find-Arma {
    $c = @()
    if ($ArmaDir) { $c += $ArmaDir }
    foreach ($k in 'HKLM:\SOFTWARE\WOW6432Node\Bohemia Interactive\arma 3', 'HKLM:\SOFTWARE\Bohemia Interactive\arma 3') {
        try { $c += (Get-ItemProperty $k -ErrorAction Stop).main } catch {}
    }
    $steam = $null
    try { $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath -replace '/', '\' } catch {}
    if (-not $steam) { $steam = "${env:ProgramFiles(x86)}\Steam" }
    $libs = @($steam)
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path $vdf) {
        $libs += (Select-String -Path $vdf -Pattern '"path"\s+"([^"]+)"' -AllMatches).Matches | ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' }
    }
    $c += $libs | ForEach-Object { Join-Path $_ 'steamapps\common\Arma 3' }
    foreach ($d in $c) { if ($d -and (Test-Path (Join-Path $d 'arma3_x64.exe'))) { return (Resolve-Path $d).Path } }
    return $null
}
$Arma = Find-Arma
if (-not $Arma) {
    Write-Host "    Arma 3 not found. Run again with:  install.ps1 -ArmaDir 'D:\path\to\Arma 3'" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Press Enter to close" }; exit 1
}
Ok "Arma 3: $Arma"
$Workshop = Join-Path (Split-Path (Split-Path $Arma)) 'workshop\content\107410'
Info "Workshop mods: $Workshop"

# admin only if the Arma folder isn't writable (Program Files)
try {
    $wprobe = Join-Path $Arma "lh_write_test.tmp"
    Set-Content $wprobe 'x' -ErrorAction Stop; Remove-Item $wprobe -ErrorAction Stop
} catch {
    if (-not (Test-Admin)) {
        Write-Host "    The Arma folder needs admin rights to write to. Asking Windows..." -ForegroundColor Yellow
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-ArmaDir', "`"$Arma`"", '-Repo', $Repo)
        if ($Offline) { $a += '-Offline' }
        Start-Process powershell -Verb RunAs -ArgumentList $a
        exit 0
    }
}

# ------------------------------------------------------------------ 2. Python
Step "Python and the voice packages"
function Find-Python {
    $probe = "import sys; print(sys.executable if sys.version_info >= (3, 9) else '')"
    foreach ($try in 'py -3.11', 'py -3', 'python') {
        $parts = $try -split ' '
        if (-not (Get-Command $parts[0] -ErrorAction SilentlyContinue)) { continue }
        try {
            $exe = if ($parts.Count -gt 1) { & $parts[0] $parts[1] -c $probe 2>$null } else { & $parts[0] -c $probe 2>$null }
            if ($LASTEXITCODE -eq 0 -and $exe -and ($exe -notmatch 'WindowsApps') -and (Test-Path "$exe".Trim())) { return "$exe".Trim() }
        } catch {}
    }
    foreach ($p in "$env:LOCALAPPDATA\Programs\Python\Python311\python.exe", "$env:ProgramFiles\Python311\python.exe") { if (Test-Path $p) { return $p } }
    return $null
}
$Py = Find-Python
if (-not $Py -and -not $Offline -and (Get-Command winget -ErrorAction SilentlyContinue)) {
    Info "installing Python 3.11 with winget ..."
    winget install -e --id Python.Python.3.11 --scope user --silent --accept-package-agreements --accept-source-agreements | Out-Null
    $Py = Find-Python
}
if (-not $Py) { Warn "Python 3.11 isn't installed. Get it from python.org (tick 'Add to PATH'), then run this again." }
else {
    Ok "Python: $Py"
    if (-not $Offline) {
        & $Py -m pip install --upgrade --quiet pip 2>&1 | Out-Null
        & $Py -m pip install --upgrade --quiet faster-whisper sounddevice numpy scipy keyboard piper-tts 2>&1 | Select-Object -Last 2 | ForEach-Object { Info $_ }
    }
    & $Py -c "import faster_whisper, sounddevice, numpy, scipy, keyboard" 2>$null
    if ($LASTEXITCODE -eq 0) { Ok "voice packages installed" } else { Warn "voice packages didn't install (see the log). Text and practice modes still work." }
    $vpk = $LASTEXITCODE
    & $Py -c "import piper" 2>$null
    if ($LASTEXITCODE -eq 0) { Ok "Piper runs inside Python (piper-tts): faster replies" } else { Info "piper-tts not installed: the pilot uses piper.exe instead" }
    $LASTEXITCODE = $vpk
    if ($LASTEXITCODE -eq 0 -and -not $Offline -and -not $SkipModel) {
        Info "fetching the Whisper speech model (about 500 MB, first time only) ..."
        & $Py -c "from faster_whisper import WhisperModel; WhisperModel('small.en', device='cpu', compute_type='int8')" 2>&1 | Select-Object -Last 1 | ForEach-Object { Info $_ }
        if ($LASTEXITCODE -eq 0) { Ok "Whisper small.en ready" } else { Warn "Whisper model download failed; it will retry the first time the AI Pilot starts." }
    }
    try {
        $dev = & $Py -c "import sounddevice as s; print(s.query_devices(kind='input')['name'])" 2>$null
        if ($dev) { Ok "microphone: $dev" }
    } catch {}
}

# ------------------------------------------------------------------ 3. Piper
Step "Piper (the pilot's voice)"
$PiperDir = Join-Path $LH 'piper'
$PiperExe = Join-Path $PiperDir 'piper.exe'
if (-not (Test-Path $PiperExe)) {
    $zip = Find-Local 'piper_windows_amd64.zip'
    if (-not $zip) {
        $zip = Join-Path $LH 'piper_windows_amd64.zip'
        if (-not (Get-File 'https://github.com/rhasspy/piper/releases/download/2023.11.14-2/piper_windows_amd64.zip' $zip)) { $zip = $null }
    }
    if ($zip) { Expand-Archive $zip $LH -Force -ErrorAction SilentlyContinue }   # the zip holds a piper\ folder
}
if (Test-Path $PiperExe) { Ok "Piper: $PiperExe" } else { Warn "Piper missing: put piper_windows_amd64.zip (github.com/rhasspy/piper releases) in Downloads and run this again." }

$VoiceDir = Join-Path $PiperDir 'voices'
New-Item -ItemType Directory -Force $VoiceDir | Out-Null
function Get-Voice($name, $hfPath) {
    $hf = "https://huggingface.co/rhasspy/piper-voices/resolve/v1.0.0/en/en_US/$hfPath"
    foreach ($f in "$name.onnx", "$name.onnx.json") {
        $d = Join-Path $VoiceDir $f
        if (Test-Path $d) { continue }
        $l = Find-Local $f
        if ($l) { Copy-Item $l $d } else { Get-File "$hf/$f" $d | Out-Null }
    }
    $o = Join-Path $VoiceDir "$name.onnx"
    if ((Test-Path $o) -and (Test-Path "$o.json")) { return $o }
    return $null
}
$Voice = Get-Voice 'en_US-joe-medium' 'joe/medium'
if ($Voice) { Ok "pilot voice: en_US-joe-medium" } else { Warn "Pilot voice missing: download en_US-joe-medium.onnx and .onnx.json (huggingface.co/rhasspy/piper-voices, en/en_US/joe/medium) into Downloads and run this again. Without it the pilot only prints." }
$BettyVoice = Get-Voice 'en_US-amy-medium' 'amy/medium'
if ($BettyVoice) { Ok "voice warnings ('Betty'): en_US-amy-medium" } else { Warn "Betty's voice (en_US-amy-medium) missing: the pilot still talks, just without the jet's voice warnings." }
$BettyDir = Join-Path $LH 'betty'
New-Item -ItemType Directory -Force $BettyDir | Out-Null
$bettyNote = Join-Path $BettyDir 'README.txt'
if (-not (Test-Path $bettyNote)) {
    Set-Content -Path $bettyNote -Encoding UTF8 -Value @'
Your own "Bitchin' Betty" clips (optional).
Put 16-bit .wav files here with these names and the AI pilot's jet uses them instead of the generated voice:
  warning.wav      "Warning, warning"          (missile defense, hit)
  altitude.wav     "Altitude, altitude"        (gun-run pull-off)
  pull_up.wav      "Pull up, pull up"          (defending low)
  fire_left.wav    "Engine fire left"
  fire_right.wav   "Engine fire right"
  bingo.wav        "Bingo, bingo"
Any you leave out use the generated voice. These stay on your PC; they're not part of the repo.
'@
}

# ------------------------------------------------------------------ 4. @bridge and @long_haul
Step "Bridge extension and the @long_haul mod"
$rel = "https://github.com/$Repo/releases/download/latest"
$tmp = Join-Path $env:TEMP "lh_install_$(Get-Random)"
New-Item -ItemType Directory -Force $tmp | Out-Null
# the DLL version these scripts need (extension\Cargo.toml); CI writes "version X" into BUILD.txt
$NeedDll = $null
$cargo = Join-Path $Root 'extension\Cargo.toml'
if (Test-Path $cargo) { $NeedDll = ([regex]::Match((Get-Content $cargo -Raw), '(?m)^version\s*=\s*"([^"]+)"')).Groups[1].Value }
function Get-ZipDllVersion($zipPath) {
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $za = [IO.Compression.ZipFile]::OpenRead($zipPath)
        try {
            $e = $za.Entries | Where-Object { $_.Name -eq 'BUILD.txt' } | Select-Object -First 1
            if (-not $e) { return $null }
            $r = New-Object IO.StreamReader($e.Open()); $t = $r.ReadToEnd(); $r.Close()
            $m = [regex]::Match($t, 'version (\S+)'); if ($m.Success) { return $m.Groups[1].Value } else { return $null }
        } finally { $za.Dispose() }
    } catch { return $null }
}
foreach ($pkg in 'bridge-dll-windows', 'long-haul-mod') {
    $z = Join-Path $tmp "$pkg.zip"
    $got = Get-File "$rel/$pkg.zip" $z
    if ($pkg -eq 'bridge-dll-windows' -and $NeedDll) {
        $v = if ($got) { Get-ZipDllVersion $z } else { $null }
        if ($v -ne $NeedDll) {
            # the release is from another repo or older: a matching build you downloaded yourself wins
            $match = $null
            foreach ($d in $SearchDirs) {
                foreach ($f in Get-ChildItem -Path $d -Filter "$pkg*.zip" -File -Recurse -Depth 2 -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) {
                    if ((Get-ZipDllVersion $f.FullName) -eq $NeedDll) { $match = $f.FullName; break }
                }
                if ($match) { break }
            }
            if ($match) { Copy-Item $match $z -Force; $got = $true; Info "using $match (DLL version $NeedDll)" }
            elseif ($got -and -not $v) { Info "the bridge DLL from github.com/$Repo doesn't say its version (an older build); if it is older than $NeedDll the bridge says so in game" }
            elseif ($got) { Warn "The bridge DLL from github.com/$Repo is version $v, but these scripts need $NeedDll. Download bridge-dll-windows.zip from the Actions run of the repo this folder came from into Downloads, then run this again. Until then some DCS data won't come across (the bridge says so in game)." }
        } else { Info "bridge DLL version $v matches these scripts" }
    }
    if (-not $got) {
        $l = Find-Local "$pkg*.zip"
        if ($l) { Copy-Item $l $z; Info "using $l" } else { Warn "$pkg.zip: no download and no copy in Downloads. Get it from github.com/$Repo (Releases or Actions)."; continue }
    }
    Expand-Archive $z (Join-Path $tmp $pkg) -Force
}
$dll = Get-ChildItem (Join-Path $tmp 'bridge-dll-windows') -Recurse -Filter bridge_x64.dll -ErrorAction SilentlyContinue | Where-Object { $_.FullName -match '\\phase1\\' } | Select-Object -First 1
if ($dll) {
    New-Item -ItemType Directory -Force (Join-Path $Arma '@bridge') | Out-Null
    Copy-Item $dll.FullName (Join-Path $Arma '@bridge\bridge_x64.dll') -Force
    $b = Get-ChildItem (Join-Path $tmp 'bridge-dll-windows') -Recurse -Filter BUILD.txt | Select-Object -First 1
    Ok "@bridge\bridge_x64.dll  $(if ($b) { Get-Content $b.FullName })"
}
$mod = Get-ChildItem (Join-Path $tmp 'long-haul-mod') -Recurse -Directory -Filter '@long_haul' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($mod) {
    $dst = Join-Path $Arma '@long_haul'
    if (Test-Path $dst) { Remove-Item $dst -Recurse -Force }
    Copy-Item $mod.FullName $dst -Recurse -Force
    Ok "@long_haul installed"
}
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue

# bridge config: where the DLL looks when the mission has no bridge\ folder
foreach ($d in (Join-Path $LH 'config'), (Join-Path $Arma '@bridge\config')) {
    New-Item -ItemType Directory -Force $d | Out-Null
    Copy-Item (Join-Path $Root 'config\transform.json'), (Join-Path $Root 'config\weapon_map.json') $d -Force
}
Ok "bridge config (transform.json, weapon_map.json) in $LH\config"

# ------------------------------------------------------------------ 5. Georgia terrain
Step "PMC Georgia terrain"
# the Georgia maps and PMC's support packs only (PMC's AGS packs are named ags_*.7z)
$TerrainWanted = '^(pmc_georgia_.*|pmc_terrain_data.*|pmc_terrain_clutter.*|ags_(build|inds|port).*)\.(7z|zip)$'
$archives = @()
$skipped = @()
foreach ($d in $SearchDirs) {
    foreach ($pat in 'pmc_*.7z', 'pmc_*.zip', 'ags_*.7z', 'ags_*.zip') {
        foreach ($f in Get-ChildItem -Path $d -Filter $pat -File -Recurse -Depth 2 -ErrorAction SilentlyContinue) {
            if ($f.Name -match $TerrainWanted) { $archives += $f } else { $skipped += $f.Name }
        }
    }
}
$archives = $archives | Sort-Object Name -Unique
if ($skipped) { Info "not needed, left alone: $(($skipped | Sort-Object -Unique) -join ', ')" }
$sz = $null
foreach ($p in "$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe") { if (Test-Path $p) { $sz = $p } }
if ($archives -and -not $sz -and -not $Offline -and (Get-Command winget -ErrorAction SilentlyContinue)) {
    Info "installing 7-Zip with winget ..."
    winget install -e --id 7zip.7zip --silent --accept-package-agreements --accept-source-agreements | Out-Null
    foreach ($p in "$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe") { if (Test-Path $p) { $sz = $p } }
}
$terrainMods = @()
foreach ($a in $archives) {
    $base = [IO.Path]::GetFileNameWithoutExtension($a.Name) -replace '_v[\d\.]+$', ''
    $target = Join-Path $Arma "@$base"
    if (Test-Path (Join-Path $target 'addons')) { Ok "$($a.Name): already installed as @$base"; $terrainMods += $target; continue }
    if (-not $sz -and $a.Extension -eq '.7z') { Warn "Can't unpack $($a.Name): install 7-Zip (7-zip.org) and run this again."; continue }
    $x = Join-Path $env:TEMP "lh_terrain_$(Get-Random)"
    if ($a.Extension -eq '.zip') { Expand-Archive $a.FullName $x -Force } else { & $sz x $a.FullName "-o$x" -y | Out-Null }
    if ($LASTEXITCODE -ne 0 -and $a.Extension -eq '.7z') {
        Warn "$($a.Name) didn't unpack (7-Zip error $LASTEXITCODE). Usually the download isn't finished: check qBittorrent shows 100%, then run this again."
        Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue; continue
    }
    # the archive holds either an @folder, or an addons folder somewhere inside
    $at = Get-ChildItem $x -Recurse -Directory -Filter '@*' | Select-Object -First 1
    $src = if ($at) { $at.FullName } else { $ad = Get-ChildItem $x -Recurse -Directory -Filter 'addons' | Select-Object -First 1; if ($ad) { Split-Path $ad.FullName } else { $null } }
    if (-not $src) { Warn "$($a.Name): no addons folder inside; unpack it by hand into $Arma\@$base"; continue }
    if (Test-Path $target) { Remove-Item $target -Recurse -Force }
    Copy-Item $src $target -Recurse -Force
    Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue
    Ok "$($a.Name) -> @$base"
    $terrainMods += $target
}
# already-installed PMC folders from an earlier run
$terrainMods += Get-ChildItem $Arma -Directory -ErrorAction SilentlyContinue | Where-Object { "$($_.Name.TrimStart('@')).7z" -match $TerrainWanted } | ForEach-Object FullName
$terrainMods = $terrainMods | Select-Object -Unique
if (-not ($terrainMods | Where-Object { $_ -match 'tskhinvali|sokhumi|georgia' })) {
    Warn "No PMC Georgia terrain yet. Download pmc_georgia_tskhinvali_v0.1.7z and PMC Terrain Data from pmctactical.org/arma3/downloads.php (torrent) into Downloads, then run this again."
}

# ------------------------------------------------------------------ 6. Steam Workshop mods
Step "Steam Workshop mods (from the presets in docs\)"
$want = @()
foreach ($h in Get-ChildItem (Join-Path $Root 'docs') -Filter 'Arma Preset - *.html') {
    $t = Get-Content $h.FullName -Raw
    $rows = [regex]::Matches($t, 'data-type="DisplayName">([^<]+)<[\s\S]*?filedetails/\?id=(\d+)')
    foreach ($r in $rows) { $want += [pscustomobject]@{ Name = $r.Groups[1].Value; Id = $r.Groups[2].Value; Preset = $h.Name } }
}
$want = $want | Sort-Object Id -Unique
$have = $want | Where-Object { Test-Path (Join-Path $Workshop $_.Id) }
$miss = $want | Where-Object { -not (Test-Path (Join-Path $Workshop $_.Id)) }
Ok "$(@($have).Count) of $(@($want).Count) Workshop mods are downloaded"
if ($miss) {
    Warn "$(@($miss).Count) Workshop mods not downloaded yet: $((@($miss) | Select-Object -First 6 | ForEach-Object Name) -join ', ')$(if (@($miss).Count -gt 6) { ', ...' }). Arma 3 Launcher > Mods > Preset > Import both files in docs\, let Steam finish, then run this again (it updates the launcher)."
}

# ------------------------------------------------------------------ 7. launchers
Step "Launchers"
# load order: the presets' order (CBA first), then local mods
$order = @()
foreach ($h in (Get-ChildItem (Join-Path $Root 'docs') -Filter 'Arma Preset - Shared.html'), (Get-ChildItem (Join-Path $Root 'docs') -Filter 'Arma Preset - Client Only.html')) {
    $t = Get-Content $h.FullName -Raw
    $order += [regex]::Matches($t, 'filedetails/\?id=(\d+)" data-type="Link"') | ForEach-Object { $_.Groups[1].Value }
}
$paths = @($order | Select-Object -Unique | Where-Object { Test-Path (Join-Path $Workshop $_) } | ForEach-Object { Join-Path $Workshop $_ })
foreach ($m in @('@bridge', '@long_haul')) { if (Test-Path (Join-Path $Arma $m)) { $paths += (Join-Path $Arma $m) } }
$paths += $terrainMods
$modArg = ($paths -join ';')
$LaunchDir = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Long Haul'
New-Item -ItemType Directory -Force $LaunchDir | Out-Null
$voiceArgs = ""
if ($Voice) {
    $voiceArgs = " --voice `"$Voice`""
    if (Test-Path $PiperExe) { $voiceArgs += " --piper `"$PiperExe`"" }
    if ($BettyVoice) { $voiceArgs += " --betty-voice `"$BettyVoice`"" }
}
$pyq = if ($Py) { "`"$Py`"" } else { 'python' }
$files = [ordered]@{
    'Play Long Haul.bat' = "@echo off`r`nrem Arma 3 with every Long Haul mod. Started directly (not through BattlEye) so @bridge can load.`r`nstart `"`" `"$Arma\arma3_x64.exe`" -noSplash -skipIntro -world=empty `"-mod=$modArg`"`r`n"
    'AI Pilot.bat' = "@echo off`r`ntitle AI Pilot - hold Caps Lock to talk`r`ncd /d `"$Root\voice`"`r`n$pyq service.py$voiceArgs --ptt `"caps lock`"`r`npause`r`n"
    'AI Pilot - drone (buddy night).bat' = "@echo off`r`ntitle AI Pilot - ISR drone - hold Caps Lock to talk`r`ncd /d `"$Root\voice`"`r`n$pyq service.py --isr$voiceArgs --ptt `"caps lock`"`r`npause`r`n"
    'Practice (no Arma).bat' = "@echo off`r`ntitle Practice - type your calls`r`ncd /d `"$Root\voice`"`r`n$pyq service.py --text --fake-arma$voiceArgs`r`npause`r`n"
    'Debrief last session.bat' = "@echo off`r`ncd /d `"$Root`"`r`nfor /f `"delims=`" %%f in ('dir /b /od `"%LOCALAPPDATA%\Arma 3\*.rpt`"') do set RPT=%%f`r`nif not defined RPT (echo No Arma log yet: play a session first. & pause & exit /b 1)`r`n$pyq tools\cas_score.py `"%LOCALAPPDATA%\Arma 3\%RPT%`" --voice-log voice\cas_log.txt`r`npause`r`n"
}
foreach ($k in $files.Keys) {
    # batch files are ASCII here: a letter outside A-Z in a folder name would become "?" and break the launcher
    if ($files[$k] -match '[^\x00-\x7F]') { Warn "$k uses a folder with a non-English letter in its name; it may not start. Move the repo (or Arma) to a plain folder name and run this again." }
    Set-Content -Path (Join-Path $LaunchDir $k) -Value $files[$k] -Encoding ASCII
    Set-Content -Path (Join-Path $Root $k) -Value $files[$k] -Encoding ASCII
}
Ok "launchers in '$LaunchDir' (and the repo folder): $($files.Keys -join ', ')"
Info "Play Long Haul loads $($paths.Count) mods."

# ------------------------------------------------------------------ 8. quick check
Step "Quick check"
if ($Py) {
    Push-Location (Join-Path $Root 'voice')
    & $Py -m unittest discover tests 2>&1 | Select-Object -Last 1 | ForEach-Object { Info "voice tests: $_" }
    Pop-Location
}
@{ installed = (Get-Date -Format o); arma = $Arma; python = $Py; piper = $PiperExe; voice = $Voice; mods = $paths } |
    ConvertTo-Json | Set-Content (Join-Path $LH 'installed.json')

Write-Host ""
if ($script:problems.Count -eq 0) {
    Write-Host "All set. Double-click 'Play Long Haul' and 'AI Pilot' in the Long Haul folder on your Desktop." -ForegroundColor Green
    Write-Host "In game: Ctrl+T = pilot's pod view, Ctrl+Shift+F9 = self-test, Addon Options > Operation Long Haul for settings."
} else {
    Write-Host "Almost there. Still to do:" -ForegroundColor Yellow
    $script:problems | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
    Write-Host "Then run Install Long Haul again; it only does what's missing."
}
try { Stop-Transcript | Out-Null } catch {}
if (-not $NoPause) { Read-Host "`nPress Enter to close" }
