<#
.SYNOPSIS
    Packs everything needed to debug the DCS-Arma bridge on THIS PC into one zip on the Desktop.

.DESCRIPTION
    Run it on both PCs after something goes wrong and send both zips. It collects:
      - the setup check (tools\bridge_doctor.ps1) output
      - DCS: ArmaBridgeExport.log, ArmaBridgeTurret.log (calibration), the [ArmaBridge] lines and
        errors from dcs.log, Export.lua, and the settings part of ArmaBridgeExport.lua
      - Arma: every [BRG] line and script error from the two newest .rpt logs
      - a fingerprint (SHA-256) of every bridge file found, so it shows at once whether the two
        PCs run the same version (a mismatch is a common cause of "messages not understood")
      - Windows version, time, and the VPN address
    Nothing is changed. Passwords, keys and personal files are not read; the zip holds only the
    files listed above. Look inside before sending if you like.

.PARAMETER ArmaDir
    Arma 3 folder, if it isn't the normal Steam location.

.PARAMETER DcsSavedGames
    DCS Saved Games folder, if it isn't Saved Games\DCS (or DCS.openbeta).

.PARAMETER Mission
    The Arma mission folder that holds bridge\ (optional; its files get fingerprinted).

.PARAMETER OutDir
    Where to put the zip. Default: the Desktop.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\bridge_bundle.ps1
#>
[CmdletBinding()]
param(
    [string]$ArmaDir = "${env:ProgramFiles(x86)}\Steam\steamapps\common\Arma 3",
    [string]$DcsSavedGames,
    [string]$Mission,
    [string]$OutDir = [Environment]::GetFolderPath('Desktop')
)

# Arma in another Steam library: use the folder the installer found (install\install.ps1 writes it)
if (-not (Test-Path (Join-Path $ArmaDir 'arma3_x64.exe'))) {
    $inst = Join-Path $env:LOCALAPPDATA 'LongHaul\installed.json'
    if (Test-Path $inst) {
        try { $a = (Get-Content $inst -Raw | ConvertFrom-Json).arma; if ($a -and (Test-Path (Join-Path $a 'arma3_x64.exe'))) { $ArmaDir = $a } } catch { Write-Verbose "installed.json unreadable: $_" }
    }
}

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$pcName = if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { [System.Net.Dns]::GetHostName() }
$work = Join-Path ([System.IO.Path]::GetTempPath()) "bridge_bundle_$stamp"
New-Item -ItemType Directory -Force $work | Out-Null
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = Split-Path -Parent $here

function Save($name, $lines) { $lines | Out-File -FilePath (Join-Path $work $name) -Encoding utf8 }
function Grab($src, $name) { if ($src -and (Test-Path $src)) { Copy-Item $src (Join-Path $work $name) -Force; "  $name" } else { "  ($name not found: $src)" } }

$index = @("DCS-Arma bridge bundle from $pcName at $(Get-Date -Format o)", "")

# ------------------------------------------------------------------ system
$sys = @(
    "OS: $([System.Environment]::OSVersion.VersionString)",
    "PowerShell: $($PSVersionTable.PSVersion)",
    "Time zone: $([System.TimeZoneInfo]::Local.Id)"
)
$ts = Get-Command tailscale -ErrorAction SilentlyContinue
if (-not $ts) { $p = "$env:ProgramFiles\Tailscale\tailscale.exe"; if (Test-Path $p) { $ts = $p } }
if ($ts) { $sys += "Tailscale: " + ((& $ts ip -4 2>$null | Select-Object -First 1) -as [string]) } else { $sys += "Tailscale: not installed" }
if (Test-Path (Join-Path $repo '.git')) {
    $g = Get-Command git -ErrorAction SilentlyContinue
    if ($g) { $sys += "Repo commit: " + (& git -C $repo rev-parse --short HEAD 2>$null) + " (" + (& git -C $repo rev-parse --abbrev-ref HEAD 2>$null) + ")" }
}
Save 'system.txt' $sys
$index += "system.txt"

# ------------------------------------------------------------------ setup check
$doctor = Join-Path $here 'bridge_doctor.ps1'
if (Test-Path $doctor) {
    $dargs = @{ ArmaDir = $ArmaDir }
    if ($DcsSavedGames) { $dargs.DcsSavedGames = $DcsSavedGames }
    $out = & $doctor @dargs *>&1 | ForEach-Object { "$_" }
    Save 'doctor.txt' $out
    $index += "doctor.txt (setup check)"
}

# ------------------------------------------------------------------ DCS
$sg = $DcsSavedGames
if (-not $sg) {
    foreach ($n in 'DCS', 'DCS.openbeta') {
        $c = Join-Path ([Environment]::GetFolderPath('UserProfile')) "Saved Games\$n"
        if (Test-Path $c) { $sg = $c; break }
    }
}
$hashFiles = @()
if ($sg -and (Test-Path $sg)) {
    $index += "", "DCS ($sg):"
    $index += Grab (Join-Path $sg 'Logs\ArmaBridgeExport.log') 'dcs_ArmaBridgeExport.log'
    $index += Grab (Join-Path $sg 'Logs\ArmaBridgeTurret.log') 'dcs_ArmaBridgeTurret.log'
    $index += Grab (Join-Path $sg 'Scripts\Export.lua') 'dcs_Export.lua'
    $exp = Join-Path $sg 'Scripts\ArmaBridgeExport.lua'
    if (Test-Path $exp) {
        # the settings and profiles only (code after them is the same for everyone)
        $lines = @(Get-Content $exp)
        $from = ($lines | Select-String -Pattern '^local HOST' | Select-Object -First 1).LineNumber
        $to = ($lines | Select-String -Pattern '^package\.path' | Select-Object -First 1).LineNumber
        if (-not $from) { $from = 1 }
        if (-not $to -or $to -le $from) { $to = $lines.Count + 1 }
        Save 'dcs_ArmaBridgeExport_settings.lua' ($lines[($from - 1)..($to - 2)])
        $index += "  dcs_ArmaBridgeExport_settings.lua"
        $hashFiles += $exp
    }
    $hook = Join-Path $sg 'Scripts\Hooks\ArmaBridge.lua'
    if (Test-Path $hook) { $hashFiles += $hook }
    $dlog = Join-Path $sg 'Logs\dcs.log'
    if (Test-Path $dlog) {
        $all = Get-Content $dlog
        $keep = $all | Where-Object { $_ -match 'ArmaBridge|ARMABRIDGE|SCRIPTING.*(error|Error)|LuaSocket|Export\.lua' }
        Save 'dcs_log_bridge.txt' $keep
        Save 'dcs_log_tail.txt' ($all | Select-Object -Last 400)
        $index += "  dcs_log_bridge.txt ($(@($keep).Count) bridge lines)", "  dcs_log_tail.txt (last 400 lines)"
    }
}

# ------------------------------------------------------------------ Arma
$rptDir = Join-Path $env:LOCALAPPDATA 'Arma 3'
if ($env:LOCALAPPDATA -and (Test-Path $rptDir)) {
    $rpts = Get-ChildItem $rptDir -Filter '*.rpt' | Sort-Object LastWriteTime -Descending | Select-Object -First 2
    $i = 0
    foreach ($r in $rpts) {
        $i++
        $lines = Get-Content $r.FullName
        $keep = $lines | Where-Object { $_ -match '\[BRG\]|\[CAS\]|\[LH\]|Error in expression|Error position|Error Undefined|Error Missing|Warning Message' }
        Save "arma_rpt$i`_bridge.txt" (@("from $($r.Name), $($r.LastWriteTime)") + $keep)
        $index += "arma_rpt$i`_bridge.txt ($(@($keep).Count) lines from $($r.Name))"
    }
}
if (Test-Path (Join-Path $ArmaDir 'arma3_x64.exe')) {
    $dll = Join-Path $ArmaDir '@bridge\bridge_x64.dll'
    if (Test-Path $dll) { $hashFiles += $dll }
}
$lhcfg = Join-Path $env:LOCALAPPDATA 'LongHaul\config'
if ($env:LOCALAPPDATA -and (Test-Path $lhcfg)) {
    Get-ChildItem $lhcfg -Filter '*.json' | ForEach-Object { Copy-Item $_.FullName (Join-Path $work "config_$($_.Name)"); $index += "config_$($_.Name)" }
    $hashFiles += (Get-ChildItem $lhcfg -Filter '*.json').FullName
}
if ($Mission -and (Test-Path (Join-Path $Mission 'bridge'))) {
    $hashFiles += (Get-ChildItem (Join-Path $Mission 'bridge') -File).FullName
}

# ------------------------------------------------------------------ fingerprints
$fp = @("SHA-256 of the bridge files on this PC. Compare with the other PC's bundle and with the repo:",
        "the same file must have the same hash on both, or they run different versions.", "")
foreach ($f in ($hashFiles | Where-Object { $_ } | Sort-Object -Unique)) {
    $h = (Get-FileHash -Algorithm SHA256 $f).Hash.Substring(0, 16)
    $fp += "$h  $f"
}
if (Test-Path (Join-Path $repo 'arma\bridge')) {
    $fp += "", "Repo copy ($repo):"
    foreach ($rel in 'arma\bridge\bridge_init.sqf', 'arma\bridge\bridge_strike.sqf', 'arma\bridge\bridge_vis.sqf', 'dcs\bridge_ms.lua',
                     'dcs\Scripts\ArmaBridgeExport.lua', 'dcs\Scripts\Hooks\ArmaBridge.lua', 'config\weapon_map.json', 'config\transform.json') {
        $f = Join-Path $repo $rel
        if (Test-Path $f) { $fp += ((Get-FileHash -Algorithm SHA256 $f).Hash.Substring(0, 16) + "  $rel") }
    }
}
Save 'fingerprints.txt' $fp
$index += "", "fingerprints.txt (versions of every bridge file)"
Save 'README.txt' $index

# ------------------------------------------------------------------ zip
New-Item -ItemType Directory -Force $OutDir | Out-Null
$zip = Join-Path $OutDir "bridge_bundle_${pcName}_$stamp.zip"
Compress-Archive -Path (Join-Path $work '*') -DestinationPath $zip -Force
Remove-Item -Recurse -Force $work
Write-Host ""
Write-Host "Bundle written: $zip" -ForegroundColor Green
Write-Host "Send it (and the other PC's) along with what you saw." -ForegroundColor Green
