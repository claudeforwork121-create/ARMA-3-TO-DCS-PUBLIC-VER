<#
.SYNOPSIS
    Checks the DCS-Arma bridge setup on THIS PC and says exactly what is missing.

.DESCRIPTION
    The bridge fails silently when one piece is missing: BattlEye on, the firewall blocking the
    port, the export script not hooked into Export.lua, DCS sending to the wrong address. Run this
    on each PC (the DCS pilot's and the Arma one). It finds which games are installed and checks:

      DCS PC   ArmaBridgeExport.lua installed and hooked into Export.lua; the address it sends to;
               the hook file; whether the mission script can use LuaSocket itself; the export
               script's own log (started? LuaSocket? calibration?); bridge lines in dcs.log;
               firewall rule for UDP 49501 in (Arma -> DCS).
      Arma PC  @bridge\bridge_x64.dll; firewall rule for UDP 49500 in (DCS -> Arma); whether
               something else holds port 49500; the bridge's [BRG] lines in the newest Arma log
               (SETUP, LINK_LOST, CAL, NET); a reminder that BattlEye must be off.
      Both     the VPN address (Tailscale), the one the other PC must send to over the internet.

    -Fix adds the missing firewall rule (asks for administrator rights). Nothing else is changed.

.PARAMETER Fix
    Add the missing Windows firewall rule(s) for the bridge port(s).

.PARAMETER ArmaDir
    Arma 3 folder, if it isn't the normal Steam location.

.PARAMETER DcsSavedGames
    DCS Saved Games folder, if it isn't Saved Games\DCS (or DCS.openbeta).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\bridge_doctor.ps1
    powershell -ExecutionPolicy Bypass -File tools\bridge_doctor.ps1 -Fix
#>
[CmdletBinding()]
param(
    [switch]$Fix,
    [string]$ArmaDir = "${env:ProgramFiles(x86)}\Steam\steamapps\common\Arma 3",
    [string]$DcsSavedGames
)

# Arma in another Steam library: use the folder the installer found (install\install.ps1 writes it)
if (-not (Test-Path (Join-Path $ArmaDir 'arma3_x64.exe'))) {
    $inst = Join-Path $env:LOCALAPPDATA 'LongHaul\installed.json'
    if (Test-Path $inst) {
        try { $a = (Get-Content $inst -Raw | ConvertFrom-Json).arma; if ($a -and (Test-Path (Join-Path $a 'arma3_x64.exe'))) { $ArmaDir = $a } } catch { Write-Verbose "installed.json unreadable: $_" }
    }
}

$script:problems = 0
function Ok($msg)   { Write-Host "    OK   $msg" -ForegroundColor Green }
function Warn($msg) { Write-Host "    WARN $msg" -ForegroundColor Yellow; $script:problems++ }
function Bad($msg)  { Write-Host "    FAIL $msg" -ForegroundColor Red; $script:problems++ }
function Info($msg) { Write-Host "         $msg" }
function Head($msg) { Write-Host ""; Write-Host "== $msg" -ForegroundColor Cyan }

function Test-FirewallPort([int]$Port, [string]$Name) {
    if (-not (Get-Command Get-NetFirewallRule -ErrorAction SilentlyContinue)) { Warn "can't read the Windows firewall here"; return }
    $rules = Get-NetFirewallRule -Enabled True -Direction Inbound -Action Allow -ErrorAction SilentlyContinue |
        Where-Object { ($_ | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue | Where-Object { $_.Protocol -eq 'UDP' -and ($_.LocalPort -eq "$Port" -or $_.LocalPort -eq 'Any') }) }
    if ($rules) {
        Ok "firewall lets UDP $Port in ($(@($rules)[0].DisplayName))"
    } elseif ($Fix) {
        try {
            New-NetFirewallRule -DisplayName $Name -Direction Inbound -Protocol UDP -LocalPort $Port -Action Allow -Profile Any -ErrorAction Stop | Out-Null
            Ok "firewall rule added: UDP $Port in ($Name)"
        } catch {
            Bad "couldn't add the firewall rule (run PowerShell as administrator): $($_.Exception.Message)"
        }
    } else {
        Bad "no firewall rule lets UDP $Port in: the other PC's messages are dropped. Run again with -Fix (as administrator)"
    }
}

function Show-Vpn {
    Head "VPN (bridge over the internet)"
    $ts = Get-Command tailscale -ErrorAction SilentlyContinue
    if (-not $ts) { $p = "$env:ProgramFiles\Tailscale\tailscale.exe"; if (Test-Path $p) { $ts = $p } }
    if ($ts) {
        $ip = (& $ts ip -4 2>$null | Select-Object -First 1)
        if ($ip) { Ok "Tailscale up: this PC is $ip (the other PC sends to this address)" }
        else { Warn "Tailscale installed but not connected: open it and sign in" }
    } else {
        Info "Tailscale not found. Same house: use this PC's LAN address. Different houses: install Tailscale on both PCs (docs/setup)."
    }
}

# ------------------------------------------------------------------ which PC is this?
$sg = $DcsSavedGames
if (-not $sg) {
    foreach ($n in 'DCS', 'DCS.openbeta') {
        $c = Join-Path ([Environment]::GetFolderPath('UserProfile')) "Saved Games\$n"
        if (Test-Path $c) { $sg = $c; break }
    }
}
$hasDcs = $sg -and (Test-Path $sg)
$hasArma = Test-Path (Join-Path $ArmaDir 'arma3_x64.exe')
if (-not $hasDcs -and -not $hasArma) {
    Bad "found neither DCS Saved Games nor Arma 3 ('$ArmaDir'). Pass -DcsSavedGames or -ArmaDir."
}

# ------------------------------------------------------------------ DCS
if ($hasDcs) {
    Head "DCS ($sg)"
    $exp = Join-Path $sg 'Scripts\ArmaBridgeExport.lua'
    $expMain = Join-Path $sg 'Scripts\Export.lua'
    if (Test-Path $exp) { Ok "ArmaBridgeExport.lua installed" } else { Bad "Scripts\ArmaBridgeExport.lua missing: copy dcs\Scripts\ArmaBridgeExport.lua there" }
    if ((Test-Path $expMain) -and (Select-String -Path $expMain -Pattern 'ArmaBridgeExport\.lua' -Quiet)) {
        Ok "Export.lua loads it"
    } else {
        Bad "Export.lua doesn't load it: add this line at the END of $expMain :"
        Info "local abOk, abErr = pcall(function() dofile(lfs.writedir() .. [[Scripts\ArmaBridgeExport.lua]]) end)"
    }
    if (Test-Path $exp) {
        $m = Select-String -Path $exp -Pattern '^local HOST, PORT, RATE = "([^"]+)", (\d+)' | Select-Object -First 1
        if ($m) {
            $h = $m.Matches[0].Groups[1].Value; $p = $m.Matches[0].Groups[2].Value
            if ($h -eq '127.0.0.1' -and -not $hasArma) { Warn "it sends to 127.0.0.1:$p (this PC), but Arma isn't on this PC: set HOST to the Arma PC's address (Tailscale address over the internet)" }
            else { Ok "it sends to ${h}:$p" }
        }
        $cal = Select-String -Path $exp -Pattern '^\s*calibrated_for = (.+),' | Select-Object -First 1
        if ($cal -and $cal.Matches[0].Groups[1].Value -eq 'nil') { Info "Apache turret/TADS calibration not recorded yet (calibrated_for = nil): see the file's header" }
    }
    $hook = Join-Path $sg 'Scripts\Hooks\ArmaBridge.lua'
    if (Test-Path $hook) { Ok "hook relay installed (Scripts\Hooks\ArmaBridge.lua)" } else { Info "hook relay not installed (only needed if the mission script can't use LuaSocket; see below)" }

    $log = Join-Path $sg 'Logs\ArmaBridgeExport.log'
    if (Test-Path $log) {
        $last = Get-Content $log -Tail 6
        $start = $last | Where-Object { $_ -match 'started:' } | Select-Object -Last 1
        if ($start -match 'LuaSocket MISSING') { Bad "the export script can't load LuaSocket: nothing is sent ($start)" }
        elseif ($start) { Ok "export script ran: $start" }
        if ($last | Where-Object { $_ -match 'first update sent' }) { Ok "it sent aircraft updates" } else { Warn "no 'first update sent' yet: fly a mission once" }
        if ($last | Where-Object { $_ -match 'calibration: (stale|suspect)' }) { Bad "Apache calibration is stale or out of range: redo it (ArmaBridgeExport.lua header)" }
    } else {
        Warn "Logs\ArmaBridgeExport.log not there yet: the export script has never run (fly a mission once, then run this again)"
    }
    $dlog = Join-Path $sg 'Logs\dcs.log'
    if (Test-Path $dlog) {
        $b = Select-String -Path $dlog -Pattern '\[ArmaBridge\]' | Select-Object -Last 8
        if ($b) {
            $tr = $b | Where-Object { $_.Line -match 'transport = (\w+)' } | Select-Object -Last 1
            if ($tr) {
                $mode = ([regex]::Match($tr.Line, 'transport = (\w+)')).Groups[1].Value
                if ($mode -eq 'hook' -and -not (Test-Path $hook)) { Bad "the mission script uses the hook transport but Scripts\Hooks\ArmaBridge.lua isn't installed" }
                else { Ok "mission script ran last time (transport: $mode)" }
            }
            $b | Where-Object { $_.Line -match 'failed|could not|check ' } | ForEach-Object { Warn ($_.Line -replace '^.*\[ArmaBridge\]\s*', '') }
        } else {
            Warn "no [ArmaBridge] lines in dcs.log: the mission didn't run bridge_ms.lua (add it as a DO SCRIPT FILE trigger)"
        }
    }
    Test-FirewallPort 49501 'DCS-Arma bridge (Arma to DCS)'
}

# ------------------------------------------------------------------ Arma
if ($hasArma) {
    Head "Arma 3 ($ArmaDir)"
    $dll = Join-Path $ArmaDir '@bridge\bridge_x64.dll'
    if (Test-Path $dll) { Ok "@bridge\bridge_x64.dll installed" } else { Bad "@bridge\bridge_x64.dll missing: run install\Install Long Haul.bat or tools\pc_setup.ps1" }
    Warn "BattlEye must be OFF when you start Arma (launcher: Server browser filters / Parameters), or the DLL is blocked"
    Test-FirewallPort 49500 'DCS-Arma bridge (DCS to Arma)'
    if (Get-Command Get-NetUDPEndpoint -ErrorAction SilentlyContinue) {
        $ep = Get-NetUDPEndpoint -LocalPort 49500 -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($ep) {
            $pname = (Get-Process -Id $ep.OwningProcess -ErrorAction SilentlyContinue).ProcessName
            if ($pname -match 'arma3') { Ok "Arma is listening on UDP 49500" } else { Bad "UDP 49500 is taken by '$pname': close it, or the bridge can't listen" }
        } else { Info "nothing listening on UDP 49500 now (normal while Arma isn't running the bridge)" }
    }
    $rptDir = Join-Path $env:LOCALAPPDATA 'Arma 3'
    $rpt = Get-ChildItem $rptDir -Filter '*.rpt' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($rpt) {
        $brg = Select-String -Path $rpt.FullName -Pattern '\[BRG\]' | Select-Object -Last 400
        if (-not $brg) { Info "newest Arma log ($($rpt.Name)) has no bridge lines: the bridge wasn't started in that session" }
        else {
            Ok "newest Arma log has $(@($brg).Count) bridge lines ($($rpt.Name))"
            foreach ($ev in 'SETUP', 'CAL', 'LINK_LOST', 'MAP', 'AMMO_MISSING', 'SOUND_MISSING') {
                $hit = $brg | Where-Object { $_.Line -match "\|$ev\|" } | Select-Object -Last 1
                if ($hit -and ($ev -ne 'MAP' -or $hit.Line -match 'ok=false')) { Warn (($hit.Line -split '\|', 4)[2..3] -join ' ') }
            }
            $net = $brg | Where-Object { $_.Line -match '\|NET\|' } | Select-Object -Last 1
            if ($net) { Info ("last network numbers: " + (($net.Line -split '\|', 4)[3])) }
            if ($brg | Where-Object { $_.Line -match 'extension not loaded' }) { Bad "bridge_x64.dll didn't load in that session: BattlEye on, or @bridge not in the mod list" }
        }
    }
}

Show-Vpn

Write-Host ""
if ($script:problems -eq 0) { Write-Host "Nothing wrong found." -ForegroundColor Green }
else { Write-Host "$($script:problems) thing(s) to look at above (the BattlEye line is a reminder, not a fault)." -ForegroundColor Yellow }
