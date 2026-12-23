<#
.SYNOPSIS
    First-night setup for the DCS-Arma bridge on the Windows gaming PC.

.DESCRIPTION
    Does the boring part of "When the PC is back" (README) in one go:
      1. Checks Python, finds Arma 3 and your Arma missions folder.
      2. Installs bridge_x64.dll into <Arma 3>\@bridge\ from the zip GitHub Actions built
         (or builds it with cargo if Rust is installed and no zip is given).
      3. Copies bridge_init.sqf, bridge_strike.sqf, bridge_vis.sqf, transform.json and weapon_map.json into a test mission's
         bridge\ folder and adds the execVM line to its init.sqf.
      4. Runs the Python tests.
      5. Optionally runs the no-DCS replay test (README step 3) and then pulls the [BRG]
         lines out of the newest Arma .rpt log.
      6. -AiCas: copies arma\ai_cas (AI pilot + ISR drone) into the mission and starts it from init.sqf.
      7. -Voice: installs the voice service's Python packages and checks Piper.
      8. -SelfTest: copies arma\selftest into the mission, waits for you to run it, and
         collects the PASS / WARN / FAIL list into selftest_result.txt.

    First boot, everything at once:
      powershell -ExecutionPolicy Bypass -File tools\pc_setup.ps1 -DllZip <zip> -Mission <folder> -AiCas -Campaign -Voice -SelfTest

    It never deletes anything. Existing files it would overwrite are copied to *.bak first.

.PARAMETER DllZip
    The "bridge-dll-windows" zip downloaded from the repo's Actions tab (latest green run).

.PARAMETER Mission
    Folder of the Eden test mission, e.g.
    "$env:USERPROFILE\Documents\Arma 3 - Other Profiles\<you>\missions\bridgetest.Altis".
    Make and save an empty mission in Eden first (one BLUFOR player on open ground).

.PARAMETER ArmaDir
    Arma 3 install folder. Default: the normal Steam location.

.PARAMETER Phase0
    Install the Phase 0 spike DLL (for Test 6) instead of the Phase 1 DLL.

.PARAMETER Replay
    After setup, wait for you to start the mission, then send a synthetic GBU-12 pass.

.PARAMETER AiCas
    Also install the AI CAS pilot and ISR drone scripts into the mission.

.PARAMETER Voice
    Install the voice service's packages (faster-whisper, sounddevice, numpy, keyboard)
    and check Piper. Pass -Piper and -PiperVoice if they're not in C:\piper.

.PARAMETER Campaign
    Install Bivouac progression and the Operation Long Haul campaign core (plus cba_settings.sqf).
    You still place the camp_main / camp_fob markers and the two boxes in Eden (arma\campaign\README.md).

.PARAMETER SelfTest
    Install arma\selftest and collect its report after you run the mission once.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\pc_setup.ps1 -DllZip "$env:USERPROFILE\Downloads\bridge-dll-windows.zip" -Mission "<mission folder>" -Replay
#>
[CmdletBinding()]
param(
    [string]$DllZip,
    [string]$Mission,
    [string]$ArmaDir = "${env:ProgramFiles(x86)}\Steam\steamapps\common\Arma 3",
    [switch]$Phase0,
    [switch]$Replay,
    [double]$TargetX,
    [double]$TargetY,
    [switch]$AiCas,
    [switch]$Voice,
    [switch]$SelfTest,
    [switch]$Campaign,
    [string]$Piper = 'C:\piper\piper.exe',
    [string]$PiperVoice = 'C:\piper\en_US-ryan-medium.onnx'
)

# Arma in another Steam library: use the folder the installer found (install\install.ps1 writes it)
if (-not (Test-Path (Join-Path $ArmaDir 'arma3_x64.exe'))) {
    $inst = Join-Path $env:LOCALAPPDATA 'LongHaul\installed.json'
    if (Test-Path $inst) {
        try { $a = (Get-Content $inst -Raw | ConvertFrom-Json).arma; if ($a -and (Test-Path (Join-Path $a 'arma3_x64.exe'))) { $ArmaDir = $a } } catch { Write-Verbose "installed.json unreadable: $_" }
    }
}

$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
$step = 0
function Step($msg) { $script:step++; Write-Host "`n[$script:step] $msg" -ForegroundColor Cyan }
function Ok($msg)   { Write-Host "    OK   $msg" -ForegroundColor Green }
function Warn($msg) { Write-Host "    WARN $msg" -ForegroundColor Yellow }
function Fail($msg) { Write-Host "    FAIL $msg" -ForegroundColor Red; exit 1 }
function Add-InitLine($mission, $line) {
    $init = Join-Path $mission 'init.sqf'
    if ((Test-Path $init) -and (Select-String -Path $init -SimpleMatch $line -Quiet)) { Ok "init.sqf already has: $line"; return }
    Backup $init
    Add-Content -Path $init -Value $line
    Ok "Added to init.sqf: $line"
}
function Backup($path) {
    if (Test-Path $path) { Copy-Item $path "$path.bak" -Force; Warn "existing $(Split-Path -Leaf $path) saved as .bak" }
}

# ---------------------------------------------------------------- 1. checks
Step "Checking Python, Arma and the mission folder"
$py = $null
foreach ($c in @('py', 'python', 'python3')) {
    if (Get-Command $c -ErrorAction SilentlyContinue) {
        $v = & $c --version 2>&1
        if ("$v" -match 'Python 3\.(\d+)' -and [int]$Matches[1] -ge 8) { $py = $c; Ok "Python: $v ($c)"; break }
    }
}
if (-not $py) { Fail "Python 3.8+ not found. Install it from python.org (tick 'Add to PATH'), then run this again." }

if (-not (Test-Path (Join-Path $ArmaDir 'arma3_x64.exe'))) {
    Fail "Arma 3 not found in '$ArmaDir'. Pass -ArmaDir '<your Arma 3 folder>'."
}
Ok "Arma 3: $ArmaDir"

if (-not $Mission) {
    $roots = @("$env:USERPROFILE\Documents\Arma 3\missions") +
             (Get-ChildItem "$env:USERPROFILE\Documents\Arma 3 - Other Profiles\*\missions" -Directory -ErrorAction SilentlyContinue | ForEach-Object FullName)
    $found = foreach ($r in $roots) { if (Test-Path $r) { Get-ChildItem $r -Directory } }
    Write-Host "    No -Mission given. Missions found:"
    $found | Sort-Object LastWriteTime -Descending | Select-Object -First 10 | ForEach-Object { Write-Host "      $($_.FullName)" }
    Fail "Re-run with -Mission '<one of the folders above>' (make an empty test mission in Eden first)."
}
if (-not (Test-Path (Join-Path $Mission 'mission.sqm'))) { Fail "'$Mission' has no mission.sqm. Save the mission in Eden first." }
Ok "Mission: $Mission"

# ---------------------------------------------------------------- 2. DLL
$which = if ($Phase0) { 'phase0' } else { 'phase1' }
Step "Installing the $which bridge_x64.dll"
$modDir = Join-Path $ArmaDir '@bridge'
New-Item -ItemType Directory -Force $modDir | Out-Null
$dst = Join-Path $modDir 'bridge_x64.dll'

if ($DllZip) {
    if (-not (Test-Path $DllZip)) { Fail "Zip not found: $DllZip" }
    $tmp = Join-Path $env:TEMP "bridge_dll_$(Get-Random)"
    Expand-Archive $DllZip $tmp -Force
    $src = Get-ChildItem $tmp -Recurse -Filter bridge_x64.dll | Where-Object { $_.FullName -match "\\$which\\" } | Select-Object -First 1
    if (-not $src) { Fail "No $which\@bridge\bridge_x64.dll inside the zip. Is it the 'bridge-dll-windows' artifact?" }
    $build = Get-ChildItem $tmp -Recurse -Filter BUILD.txt | Select-Object -First 1
    if ($build) { Ok (Get-Content $build.FullName) }
} elseif (Get-Command cargo -ErrorAction SilentlyContinue) {
    $crate = if ($Phase0) { Join-Path $Repo 'phase0\extension' } else { Join-Path $Repo 'extension' }
    Write-Host "    No -DllZip; building with cargo (first build takes a few minutes)..."
    & cargo build --release --manifest-path (Join-Path $crate 'Cargo.toml')
    if ($LASTEXITCODE -ne 0) { Fail "cargo build failed" }
    $src = Get-Item (Join-Path $crate 'target\release\bridge.dll')
} else {
    Fail "Give -DllZip (download 'bridge-dll-windows' from the repo's Actions tab) or install Rust from rustup.rs."
}
Backup $dst
Copy-Item $src.FullName $dst -Force
Ok "Installed $dst"
Warn "In the Arma 3 Launcher: Mods > ... > Add watched folder/local mod > '$modDir', enable it, and set BattlEye OFF in Parameters."

# ---------------------------------------------------------------- 3. mission files
Step "Copying the bridge files into the mission"
if ($Phase0) {
    foreach ($f in Get-ChildItem (Join-Path $Repo 'phase0\arma') -Filter *.sqf) {
        Backup (Join-Path $Mission $f.Name); Copy-Item $f.FullName $Mission -Force
    }
    Ok "Phase 0 test scripts copied. Follow phase0\README.md Test 6."
} else {
    $bdir = Join-Path $Mission 'bridge'
    New-Item -ItemType Directory -Force $bdir | Out-Null
    foreach ($f in @('arma\bridge\bridge_init.sqf', 'arma\bridge\bridge_strike.sqf', 'arma\bridge\bridge_vis.sqf', 'config\transform.json', 'config\weapon_map.json')) {
        $d = Join-Path $bdir (Split-Path -Leaf $f)
        Backup $d; Copy-Item (Join-Path $Repo $f) $d -Force
    }
    Ok "bridge\ has bridge_init.sqf, bridge_strike.sqf, bridge_vis.sqf, transform.json, weapon_map.json"
    $init = Join-Path $Mission 'init.sqf'
    $line = '[] execVM "bridge\bridge_init.sqf";'
    if ((Test-Path $init) -and (Select-String -Path $init -SimpleMatch $line -Quiet)) {
        Ok "init.sqf already starts the bridge"
    } else {
        Backup $init
        Add-Content -Path $init -Value $line
        Ok "Added the execVM line to init.sqf"
    }
}

# ---------------------------------------------------------------- 4. tests
Step "Running the Python tests"
Push-Location (Join-Path $Repo 'tools')
& $py -m unittest test_transform test_scenario_gen test_score test_replay test_killhouse test_progression test_cas_score 2>&1 | Select-Object -Last 3 | ForEach-Object { Write-Host "    $_" }
$pyOk = $LASTEXITCODE -eq 0
Pop-Location
if ($pyOk) { Ok "Python tests pass" } else { Warn "Python tests failed. Paste the output to Claude before going further." }
Push-Location (Join-Path $Repo 'voice')
& $py -m unittest discover tests 2>&1 | Select-Object -Last 3 | ForEach-Object { Write-Host "    $_" }
$vOk = $LASTEXITCODE -eq 0
Pop-Location
if ($vOk) { Ok "Voice tests pass" } else { Warn "Voice tests failed. Paste the output to Claude." }

# ---------------------------------------------------------------- AI CAS, voice, self-test
if ($Campaign -and -not $Phase0) {
    Step "Installing progression and the campaign core into the mission"
    foreach ($sub in @('progression', 'campaign')) {
        $d = Join-Path $Mission $sub
        New-Item -ItemType Directory -Force $d | Out-Null
        foreach ($f in Get-ChildItem (Join-Path $Repo "arma\$sub") -Filter *.sqf) { Backup (Join-Path $d $f.Name); Copy-Item $f.FullName $d -Force }
    }
    $cba = Join-Path $Mission 'cba_settings.sqf'
    Backup $cba; Copy-Item (Join-Path $Repo 'arma\campaign\cba_settings.sqf') $cba -Force
    Ok "progression\, campaign\ and cba_settings.sqf copied"
    Add-InitLine $Mission '[] execVM "progression\prog_init.sqf";'
    Add-InitLine $Mission '[] execVM "campaign\camp_init.sqf";'
    Warn "In Eden: markers camp_main and camp_fob, crates named camp_main_box and camp_fob_box (see arma\campaign\README.md)."
}

if ($AiCas -and -not $Phase0) {
    Step "Installing the AI CAS pilot and ISR drone into the mission"
    $d = Join-Path $Mission 'ai_cas'
    New-Item -ItemType Directory -Force $d | Out-Null
    foreach ($f in Get-ChildItem (Join-Path $Repo 'arma\ai_cas') -Filter *.sqf) { Backup (Join-Path $d $f.Name); Copy-Item $f.FullName $d -Force }
    Ok "ai_cas\ copied"
    Add-InitLine $Mission '[] execVM "ai_cas\ai_cas_init.sqf";'
    Add-InitLine $Mission '[] execVM "ai_cas\ai_cas_isr.sqf";'
    Add-InitLine $Mission '[] execVM "ai_cas\ai_cas_rover.sqf";'
    Add-InitLine $Mission '[] execVM "ai_cas\ai_cas_view.sqf";'
    Warn "Optional: place a map marker named aicas_hold where the jet should orbit."
}

if ($Voice) {
    Step "Voice service packages"
    & $py -m pip install --upgrade faster-whisper sounddevice numpy keyboard 2>&1 | Select-Object -Last 2 | ForEach-Object { Write-Host "    $_" }
    if ($LASTEXITCODE -eq 0) { Ok "faster-whisper, sounddevice, numpy, keyboard installed" } else { Warn "pip install failed. Paste the output to Claude." }
    & $py -c "import faster_whisper, sounddevice, numpy, keyboard; print('imports ok'); print(sounddevice.query_devices(kind='input')['name'])" 2>&1 | ForEach-Object { Write-Host "    $_" }
    if (Test-Path $Piper) { Ok "Piper: $Piper" } else { Warn "Piper not found at $Piper. Download piper (Windows zip) and a voice from github.com/rhasspy/piper releases into C:\piper. Without it the pilot only prints text." }
    if (Test-Path $PiperVoice) { Ok "Piper voice: $PiperVoice" } elseif (Test-Path $Piper) { Warn "Piper voice not found at $PiperVoice (needs the .onnx and its .onnx.json)." }
    Write-Host "    First run downloads the Whisper small.en model (about 500 MB) automatically."
    $pArgs = if ((Test-Path $Piper) -and (Test-Path $PiperVoice)) { " --piper `"$Piper`" --voice `"$PiperVoice`"" } else { "" }
    Write-Host "    Start it:  cd voice; $py service.py$pArgs --ptt `"caps lock`"     (add --isr on buddy nights)"
}

if ($SelfTest -and -not $Phase0) {
    Step "Self-test"
    $d = Join-Path $Mission 'selftest'
    New-Item -ItemType Directory -Force $d | Out-Null
    Copy-Item (Join-Path $Repo 'arma\selftest\selftest.sqf') $d -Force
    Add-InitLine $Mission '[] spawn { sleep 5; [] execVM "selftest\selftest.sqf" };'
    Write-Host "    Start Arma (@bridge on, BattlEye off), open the mission in Eden, press Play, wait for the SELF-TEST hint."
    Read-Host '    Press Enter when the hint has shown'
    $rpt = Get-ChildItem "$env:LOCALAPPDATA\Arma 3" -Filter *.rpt -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $rpt) { Warn "No .rpt log found in $env:LOCALAPPDATA\Arma 3" }
    else {
        $lines = Select-String -Path $rpt.FullName -Pattern '\[SELFTEST\]|Error in expression|Error position|Error Missing|Error Undefined|Error Generic' | ForEach-Object Line
        $out = Join-Path $Repo 'selftest_result.txt'
        $lines | Set-Content $out
        $fails = @($lines | Where-Object { $_ -match '\|FAIL\|' })
        $sum = $lines | Where-Object { $_ -match 'SUMMARY' } | Select-Object -Last 1
        if ($sum) { Ok $sum } else { Warn "No SELFTEST summary in $($rpt.Name). Did the mission run?" }
        foreach ($f in $fails) { Write-Host "    $f" -ForegroundColor Red }
        Ok "Saved to $out. Paste it to Claude."
    }
}

# ---------------------------------------------------------------- 5. replay test
if ($Replay -and -not $Phase0) {
    Step "No-DCS replay test (README step 3)"
    Write-Host @"
    1. Start Arma with @bridge enabled and BattlEye off. Open the mission in Eden and press Play (preview).
    2. Esc > debug console > run:  copyToClipboard str getPosASL player
       Pick a target point about 1 km away from those x, y numbers (NOT on yourself).
"@
    if (-not $PSBoundParameters.ContainsKey('TargetX')) { $TargetX = [double](Read-Host '    Target x') }
    if (-not $PSBoundParameters.ContainsKey('TargetY')) { $TargetY = [double](Read-Host '    Target y') }
    Read-Host '    Press Enter when the mission is running'

    $rpt0 = Get-ChildItem "$env:LOCALAPPDATA\Arma 3" -Filter *.rpt -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($rpt0) {
        $initLine = Select-String -Path $rpt0.FullName -Pattern '\[BRG\]\|.*\|INIT\|' | Select-Object -Last 1
        $notLoaded = Select-String -Path $rpt0.FullName -SimpleMatch 'bridge extension not loaded' -Quiet
        if ($initLine) { Ok "Bridge started: $($initLine.Line)" }
        elseif ($notLoaded) { Fail "Arma says the extension isn't loaded. Enable @bridge in the Launcher and turn BattlEye off." }
        else { Warn "No bridge INIT line in $($rpt0.Name) yet. Carrying on, but check init.sqf ran." }
    }
    & $py (Join-Path $Repo 'tools\replay.py') attack --tx $TargetX --ty $TargetY --weapon GBU_12 --send
    if ($LASTEXITCODE -ne 0) { Warn "replay.py exited with an error" }
    Write-Host "    A jet should run in from the east and a bomb land at the point. Waiting 20 s for the log..."
    Start-Sleep -Seconds 20

    $rpt = Get-ChildItem "$env:LOCALAPPDATA\Arma 3" -Filter *.rpt -ErrorAction SilentlyContinue |
           Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $rpt) { Warn "No .rpt log found in $env:LOCALAPPDATA\Arma 3" }
    else {
        $brg = Select-String -Path $rpt.FullName -Pattern '\[BRG\]' | ForEach-Object Line
        $out = Join-Path $Repo 'phase1_replay_result.txt'
        $brg | Set-Content $out
        if ($brg.Count -gt 0) {
            Ok "$($brg.Count) [BRG] lines found. Last few:"
            $brg | Select-Object -Last 8 | ForEach-Object { Write-Host "      $_" }
            Ok "All of them saved to $out. Paste that file to Claude."
        } else {
            Warn "No [BRG] lines in $($rpt.Name). Check the chat for an extension error, that @bridge is enabled and BattlEye is off."
        }
    }
}

Write-Host "`nDone. Next: docs/first-boot.md in the repo, step by step." -ForegroundColor Cyan
