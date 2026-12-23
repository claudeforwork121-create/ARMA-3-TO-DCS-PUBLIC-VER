# Matching map, one command (docs/design/matching-map.md, "Automatic route").
#   powershell -ExecutionPolicy Bypass -File tools\make_map.ps1 -Lat 41.985 -Lon 44.115 -Name gori_dcs
# 1. writes the GameRealisticMap config and config\transform.json for the box
# 2. builds the Arma 3 terrain mod with GameRealisticMap's command line (no Terrain Builder)
# 3. if a DCS terrain dump exists, lines the transform up with DCS's roads
# Needs: Python 3.8+, GameRealisticMap Studio installed and opened once, Arma 3 + Arma 3 Tools,
# Mikero's PboProject (GameRealisticMap's own requirements). Untested on a real PC.
param(
    [Parameter(Mandatory = $true)][double]$Lat,
    [Parameter(Mandatory = $true)][double]$Lon,
    [Parameter(Mandatory = $true)][string]$Name,
    [int]$Grid = 4096,
    [double]$Cell = 4,
    [string]$Assets = "builtin:CentralEurope.grma3a",
    [string]$Grma3 = $env:GRMA3,
    [string]$Dump = "$env:USERPROFILE\Saved Games\DCS\ArmaBridge\terrain"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$tools = Join-Path $root "tools"
$cfgDir = Join-Path $root "map"
$grma3m = Join-Path $cfgDir "$Name.grma3m"
$transform = Join-Path $root "config\transform.json"

Write-Host "== 1/3 config"
python "$tools\auto_map.py" config --lat $Lat --lon $Lon --name $Name --grid $Grid --cell $Cell --assets $Assets --transform "$transform" --out "$grma3m"
if ($LASTEXITCODE -ne 0) { throw "config failed" }

Write-Host "== 2/3 build (GameRealisticMap genmod: minutes to hours for a 16 km box)"
$buildArgs = @("$tools\auto_map.py", "build", "--config", "$grma3m")
if ($Grma3) { $buildArgs += @("--grma3", $Grma3) }
python @buildArgs
if ($LASTEXITCODE -ne 0) { throw "build failed (see GameRealisticMap's output above)" }

Write-Host "== 3/3 align with DCS"
if (Test-Path (Join-Path $Dump "surface.asc")) {
    python "$tools\auto_map.py" align --transform "$transform" --dump "$Dump" --fetch --save-osm (Join-Path $cfgDir "$Name.osm.json")
    if ($LASTEXITCODE -ne 0) { Write-Warning "align didn't change transform.json (see above): the map still works, with DCS's own offset uncorrected" }
} else {
    Write-Warning "No DCS terrain dump at $Dump yet: run the dump once (docs/design/matching-map.md, step 2), then: python tools\auto_map.py align --transform config\transform.json --dump `"$Dump`" --fetch"
}
Write-Host "Done. Copy config\transform.json into the mission's bridge\ folder (the installer does this for @long_haul)."
