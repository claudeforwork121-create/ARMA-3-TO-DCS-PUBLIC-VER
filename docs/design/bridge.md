# DCS ↔ Arma 3 Bridge: Design Document

Version 0.2, 12 Dec 2026. Status: Phase 0 tests and Phase 1 code written; the code is tested outside the games (Rust, Python, Lua against a fake DCS API), nothing has run in DCS or Arma yet.

Items marked **VERIFY** are things I believe but couldn't confirm. They get tested in Phase 0, before anything depends on them.

**API check, 14 Dec 2026 (Hoggit wiki, pages last edited Mar 2022, so Phase 0 still decides):**
- `S_EVENT_SHOT` does not fire for guns or autocannons; those come only through `S_EVENT_SHOOTING_START/END`. The design already handles the gun that way.
- `S_EVENT_SHOOTING_START` carries `weapon_name` (string) and `target`. Its numeric ID moved from 22 to 23 in 2.5.5, so code must use `world.event.*` names, never numbers. `bridge_ms.lua` and the Phase 0 tests already do.
- `Spot.createLaser` accepts codes **1111–1788** only. ACE lets the JTAC set other codes (for example 1888). `bridge_ms.lua` now checks the code: an invalid one falls back to 1688 and the pilot gets a one-time on-screen warning. A Lua test covers this.
- The wiki gives no line-of-sight rule for `Spot.createLaser`, so the §6.3 VERIFY stands (Phase 0 Test 3 logs terrain LOS).
- `net.dostring_in` lists the states `config`, `mission` and `export` only; `server` isn't listed. Phase 0 Test 1 still decides which state reaches the mission scripting environment.
- Cursor on Target is no longer needed: real TAK apps aren't a goal (§7.5). Tacview ACMI is optional, only if `replay.py` should ever read Tacview recordings.

---

## 1. Goal

One pilot flies a real aircraft in DCS World. Arma 3 players (JTAC, squad, enemies) play on an Arma terrain that matches his patch of DCS ground. The two games stay in sync, so that:

| # | Requirement | Direction |
|---|---|---|
| R1 | Arma players see the DCS jet live, smooth, in the right place and attitude | DCS → Arma |
| R2 | DCS weapons are visible in flight in Arma and do real Arma damage on impact, gun included | DCS → Arma |
| R3 | The JTAC's laser, IR pointer and smoke appear in DCS at the same spot, with the same laser code | Arma → DCS |
| R4 | Arma units (friendly and enemy) appear in DCS so the pilot can find them on his pod | Arma → DCS |
| R5 | The pilot sees terrain accurate enough to follow a talk-on | Both (terrain match + stand-in objects + camera feed) |
| R6 | Arma air defense can damage the DCS jet (approved) | Arma → DCS |
| R7 | The JTAC sees the DCS jet, friendlies and his marks live on an **in-game** ATAK-style tablet (no phone or external TAK app) | DCS → Arma |

Not goals: matching every building or tree, real TAK apps (ATAK/iTAK/WinTAK) or ARMATAK, which only feed external apps, more than one DCS pilot (v1).

**Added 23 Dec 2026 (design in [radio-srs.md](radio-srs.md)):**

| # | Requirement | Direction |
|---|---|---|
| R8 | Radios: Arma players, the DCS pilot and the AI pilot share SRS frequencies directly (replaces the 12 Dec Discord decision) | Both |
| R9 | Ride-along helicopters: a DCS helicopter is a boardable Arma vehicle; players ride, land and get out | DCS → Arma |

Also added 23 Dec 2026, to match the rival setup:
- **Server telemetry** (`bridge_ms.lua` `server_telemetry`): the mission script on the DCS server reads the pilot's aircraft itself, so the pilot needs no Export.lua. Every other blue player aircraft goes out as `air`. Arma logs them, TAK shows them, and since 23 Dec every Arma screen draws each one as a smoothed local stand-in, 4 updates a second, heading only. Settings: `air_draw`, `air_stale_s`, `air_class_fixed`, `air_class_rotary`. They can't be shot at: only the main aircraft has a shadow. The Apache's turret, TADS and laser trigger still need Export.lua.
- **TAK feed** (`tak.json`): Cursor-on-Target for real TAK apps. This reverses the 14 Dec note above: it's optional, on top of cTab, not instead of it.
- **ROVER feed** (`rover.json`): the DCS pilot's pod or TADS picture on an Arma screen and in any browser, the other direction from the mirrored units. See [rover.md](rover.md).
- **Laser safety-zone warning** (JP 3-09.3 Fig V-13): a DCS aircraft inbound within 10 km and inside 10° of a ground laser's target-to-designator line gets a DCS notice, and the designator gets a hint.
- **Matching map tools**: [matching-map.md](matching-map.md).

---

## 2. Map choice

**DCS map: Caucasus (free). Terrain box: about 16 × 16 km around Gori, Georgia.**

- Free, so any member of the group can fly without buying a map.
- Real-world area with good OpenStreetMap coverage for building the Arma side.
- Talk-on features at every scale: the Mtkvari (Kura) river, the E60 highway and rail line, Gori town edge, farm plots, and the hills and Liakhvi valley to the north.
- Runner-up: DCS Afghanistan (Kandahar or Helmand area), which fits your scenarios better on theme. Costs money, 300 GB+, and currently has terrain/object clipping problems that would make matching harder. Good second map once the bridge works.

**VERIFY:** fly the box in DCS before building anything in Arma, and confirm DCS has the river, highway, rail and town edge where the real ones are.

---

## 3. Architecture

```
DCS machine (pilot hosts)                          Arma server (dedicated or host)
┌──────────────────────────────┐                  ┌────────────────────────────────┐
│ Export.lua                   │  UDP :49500      │ bridge_x64.dll (Rust, arma-rs) │
│  - own-jet telemetry 30 Hz   │ ───────────────► │  - UDP listener thread         │
│                              │                  │  - coordinate transform        │
│ Hooks/ArmaBridge.lua         │  UDP :49500      │  - queues → ExtensionCallback  │
│  - polls mission state       │ ───────────────► │                                │
│  - sends weapon/gun events   │                  │ SQF (server)                   │
│  - receives Arma commands    │ ◄─────────────── │  - spawns Arma munitions       │
│    and injects into mission  │  UDP :49501      │  - collects laser/IR/smoke,    │
│                              │                  │    units, AA hits → DLL → UDP  │
│ Mission script (bridge_ms)   │                  │  - relays jet state to clients │
│  - S_EVENT_SHOT / SHOOTING_* │                  └───────────────┬────────────────┘
│  - tracks weapons to impact  │                                  │ remoteExec ~20 Hz
│  - spawns proxies, spots,    │                  ┌───────────────▼────────────────┐
│    smoke, statics            │                  │ Each Arma client               │
└──────────────────────────────┘                  │  - local proxy jet + weapons   │
                                                  │  - interpolation every frame   │
                                                  └────────────────────────────────┘
```

Design decisions:

1. **The pilot hosts DCS** (single-player or his own MP server). That way his Export.lua and mission scripts both run on his machine, and public-server export locks don't matter.
2. **The bridge DLL lives on the Arma server only.** Clients never load it; the server relays state to them.
3. **The coordinate transform lives in the DLL**, so both game-side scripts stay simple: DCS sends lat/lon, Arma sends Arma world positions.
4. **Telemetry comes from Export.lua; events come from the mission script.** Export runs every frame, which gives the smoothest jet. Mission events (`S_EVENT_SHOT`, `S_EVENT_SHOOTING_START/END`) are the reliable way to catch weapons.
5. **Two transports, picked at start-up.** Default "hook": no un-sandboxing; the hook script has networking, pushes commands into the mission with `net.dostring_in` and drains an outbox the mission script fills. **VERIFY** which state name reaches the mission scripting environment (`'server'` vs `'mission'` + `a_do_script`); Phase 0 Test 1. Fallback "direct": if MissionScripting.lua is de-sanitised for `require`, `bridge_ms.lua` uses LuaSocket itself. It detects which one it has and logs it.

---

## 4. Coordinate transform

### 4.1 Frames

| Frame | Axes | Notes |
|---|---|---|
| DCS internal | x = north, z = east, y = up (m) | Map-specific projection. Don't send this over the wire. |
| Geographic | lat, lon (WGS-84), alt MSL (m) | What DCS sends. `LoGetSelfData().LatLongAlt` in export, `coord.LOtoLL` in mission scripts. |
| UTM 38N | easting, northing (m) | Gori is about 44°E, so zone 38. |
| Arma world | x = east, y = north, z = up (m) | Origin is the SW corner of the Arma terrain. `getPosASL` / `setPosASL`. |

### 4.2 Pipeline

```
DCS → Arma:  lat/lon ──(proj: WGS84→UTM38N)──► E,N ──(− box origin)──► local ──(affine A)──► Arma x,y
Arma → DCS:  Arma x,y ──(A⁻¹)──► local ──(+ box origin)──► E,N ──(UTM38N→WGS84)──► lat/lon ──(coord.LLtoLO in DCS)──► DCS point
```

- **Box origin:** the UTM coordinate of the Arma terrain's SW corner, chosen when the terrain is built. (Terrain Builder's own 200000/0 offset is internal to the tool; the in-game origin is 0,0.)
- **Affine A:** a 6-parameter 2D fit (scale, rotation, shear, offset) from calibration landmarks. It soaks up small differences between DCS's projection and real UTM. Start with the identity.
- **Height:**
  - Jet: send *height above DCS ground* (`alt − LoGetAltitude(x,z)` in export, or `land.getHeight` in mission) and place it at the same height above *Arma* ground (`getTerrainHeightASL`). This keeps the jet out of hills that only exist in one game.
  - Impacts: ignore DCS altitude. Put the explosion on Arma ground at the transformed x,y.
  - Laser/IR/smoke into DCS: send x,y only; DCS puts them on its ground with `land.getHeight`. A laser on a building wall becomes a spot on the ground, which is close enough at the distances a pod works at.

### 4.3 Calibration

1. Pick 10–20 landmarks you can find in both games: bridge ends, road junctions, rail crossings, field corners. Spread them across the box.
2. Record each one's DCS lat/lon (F10 map or a scripted marker) and its Arma position.
3. Fit A by least squares (Python + `pyproj` + `numpy`; script in `tools/calibrate.py`).
4. Report per-landmark error. Target: **under 5 m RMS horizontal**. Write the fitted A to `transform.json`, which the DLL loads at start.
5. Also note DCS-vs-Arma ground height at each landmark. Big differences show where line-of-sight will disagree between the two games.

---

## 5. Messages

UDP, one JSON object per datagram, UTF-8, under 1,200 bytes. Every message has:

```json
{ "t": "<type>", "seq": 1234, "ts": 5321.27 }
```

`seq` increases per sender (receiver drops anything older than the last seen). `ts` is the sender's game time in seconds.

### 5.1 DCS → Arma (port 49500)

| `t` | Rate | Fields |
|---|---|---|
| `hello` | 1 Hz | `ver`, `map`, `pilot`, `airframe` (e.g. `"A-10C_2"`) |
| `jet` | 30 Hz | `lat`, `lon`, `agl`, `hdg`, `pitch`, `bank` (rad), `vel` [N,E,U] m/s, `gear` 0–1, `flaps` 0–1, `ab` 0/1; optional `gaz`, `gel`: turret gun angles in degrees from the nose (right, up positive), sent only for a calibrated turret airframe (AH-64D); optional `taz`, `tel`, `las`: sight (TADS) line of sight and laser firing |
| `hello` extras | 1 Hz | `dver`: DCS version; `cal`: Apache calibration `ok` / `unchecked` / `stale` / `suspect` / `none` |
| `cm` | on release | `flare`, `chaff`: how many were released since the last `cm` (Export.lua, from `LoGetSnares`) |
| `mission` | 5 s | `map`: the loaded DCS map (mission script, `env.mission.theatre`); `up`: mission time (back to ~0 = restart); `lag`: how late DCS's scheduler ran (busy DCS) |
| `bldg` | 20 s | `pts`: DCS's own buildings near the aircraft, `[lat, lon, height]` each, 20 per message |
| `wshot` | event | `id`, `type` (DCS weapon type name), `cat` (bomb/missile/rocket), plus position fields |
| `wpos` | 10 Hz per live weapon | `id`, `lat`, `lon`, `agl`, `vel` |
| `wimp` | event | `id`, `type`, `lat`, `lon`, `agl`, `vel` (last known point, its height, and velocity there) |
| `gun` | event | `on` true/false, `type` |
| `jetdead` | event | `cause` |

Example:

```json
{"t":"jet","seq":88121,"ts":5321.27,"lat":41.9852,"lon":44.1124,"agl":1520.4,
 "hdg":1.571,"pitch":-0.31,"bank":0.52,"vel":[-12.1,180.3,-55.0],"gear":0,"flaps":0,"ab":0}
```

### 5.2 Arma → DCS (port 49501)

| `t` | Rate | Fields |
|---|---|---|
| `laser` | 5 Hz while on | `id` (JTAC), `x`, `y` (Arma), `code` (1111–1788, e.g. 1688; anything else falls back to 1688 in DCS) |
| `laseroff` | event | `id` |
| `ir` / `iroff` | 5 Hz / event | `id`, `x`, `y` |
| `strobe` / `strobeoff` | 1 Hz while on / event | `id`, `x`, `y` (the JTAC's own position), `mode` (`flash` default, or `steady`) |
| `smoke` | event | `x`, `y`, `color` (green/red/white/orange/blue) |
| `unit` | 2 Hz per mirrored unit that moved or turned, else every 3 s | `id`, `side` (blue/red), `kind` (`inf_rifle`, `inf_mg`, `inf_at`, `sam_manpads`, `car`, `truck`, `apc`, `ifv`, `tank`…), `x`, `y`, `hdg`, `lx`/`ly` (where it will be in 1.5 s; converted to `llat`/`llon`) |
| `unitgone` | event | `id`, `dead` true/false |
| `static` | event | `id`, `kind` (`bldg_small`, `bldg_large`, `wall`…), `x`, `y`, `hdg` |
| `hit` | event | `weapon` (Arma ammo class), `dmg` 0–1 |
| `notice` | event | `text`: shown to the pilot with `trigger.action.outTextForCoalition` (scenario injects such as BINGO). Added 12 Dec 2026 |

The DLL converts Arma x,y to lat/lon before sending, so the DCS side only calls `coord.LLtoLO`.

---

## 6. DCS side

### 6.1 Export.lua (own-jet telemetry)

Chain into the existing `Saved Games\DCS\Scripts\Export.lua` (`dofile(lfs.writedir()..[[Scripts\ArmaBridgeExport.lua]])`) so it doesn't break Tacview/SRS.

- `LuaExportStart`: open a LuaSocket UDP socket, non-blocking.
- `LuaExportAfterNextFrame`: every 1/30 s send `jet`, built from `LoGetSelfData()` (LatLongAlt, Heading, Pitch, Bank), `LoGetVectorVelocity()`, `LoGetMechInfo()` (gear/flaps), and ground height for `agl`.
- `LuaExportStop`: close the socket.

### 6.2 Hook script (`Scripts\Hooks\ArmaBridge.lua`)

- `onSimulationStart`: inject `bridge_ms.lua` into the mission state (`net.dostring_in`).
- `onSimulationFrame`: every ~33 ms
  1. Poll the mission outbox (`net.dostring_in` returns a string; mission side serializes and clears its queue) and send each message to Arma.
  2. Read any UDP packets from Arma and inject the matching calls (below).

### 6.3 Mission script (`bridge_ms.lua`)

Weapons:
- `world.addEventHandler` on `S_EVENT_SHOT` (initiator = the pilot's unit): store the weapon object, queue `wshot`.
- A 0.1 s `timer.scheduleFunction` loop: for each tracked weapon, if `weapon:isExist()`, queue `wpos` from `weapon:getPoint()` → `coord.LOtoLL`; else queue `wimp` with the last point and drop it.
- `S_EVENT_SHOOTING_START` / `S_EVENT_SHOOTING_END`: queue `gun`.
- On the first test, log `weapon:getTypeName()` for every store the pilot can carry. Those strings fill the weapon map (§8).

Commands from Arma:

| Message | DCS call |
|---|---|
| `laser` | `Spot.createLaser(jtacProxy, nil, point, code)` the first time, then `spot:setPoint(point)`. `laseroff` → `spot:destroy()` |
| `ir` | `Spot.createInfraRed(jtacProxy, nil, point)` |
| `strobe` | A blue infantry unit is spawned at the JTAC's point (the beam needs a source object there; respawned if he moves more than 10 m). Every 0.05 s a scheduler creates `Spot.createInfraRed(strobeUnit, nil, point 120 m straight up)` for the lit 0.15 s of each 1.5 s cycle and destroys it for the rest. Refreshed at 1 Hz; **dropped after 4 s without a refresh**. `strobeoff` → destroy spot and unit. Fallback geometry `strobe_geom = "ground"`: a dot 15 m away. **UNTESTED**: Phase 0 Test 8 |
| `smoke` | `trigger.action.smoke(point, trigger.smokeColor.Green)` (and so on). DCS smoke lasts about 5 min |
| `unit` | First time: `coalition.addGroup` (one unit per group), weapons hold, invisible to DCS AI, immortal. After that: at most every 0.4 s a route from where it is to the lead point at the speed that reaches it in 1.5 s (`Off Road`); stand still when within 1 m; re-spawn only if more than 40 m (80 m vehicle) off |
| `unitgone` | `Unit.destroy()`, or `trigger.action.explosion` at its point if `dead` so it burns on the pod |
| `static` | `coalition.addStaticObject(country, staticTable)` |
| `hit` | `trigger.action.explosion(jetPoint, power)` scaled from `dmg` (tune so a MANPADS hit hurts and a ZU-23 burst damages a little) |

`jtacProxy` is a blue infantry unit placed in the mission (hidden on the map, invisible to AI if needed) that `Spot.createLaser` uses as its source. Laser spots need a source unit. **VERIFY** whether the source unit needs line of sight to the point; if it does, move the proxy to the JTAC's transformed position each update.

---

## 7. Arma side

### 7.1 Extension (`bridge_x64.dll`, Rust + arma-rs)

- `init`: load `transform.json` and ports, start the UDP thread.
- The UDP thread parses each JSON message, transforms coordinates, and queues the result. It never blocks the game.
- Delivery to SQF: arma-rs context callbacks fire the `ExtensionCallback` mission event handler with (name, function, data). One callback per message type.
- `send` function: SQF calls `"bridge" callExtension ["send", [json]]` for Arma → DCS messages. It returns at once; the DLL transforms and sends on its own thread.
- Logs to `bridge.log` with counts and latency every 10 s.

### 7.2 Server SQF

- `ExtensionCallback` handler routes to `bridge_fnc_onJet`, `bridge_fnc_onWeaponShot`, and so on.
- Jet: store the newest state and `remoteExec` it to all clients at ~20 Hz (send only the newest; drop stale).
- Impacts: `bridge_strike.sqf` follows the weapon's last line of flight through the Arma world and sets the mapped ammo off at the first surface it meets. Created on the server, so damage and ACE fragmentation are authoritative and everyone sees the same thing.
- Gun: on `gun on`, take the jet's position and nose direction, find the aim point on Arma ground (`terrainIntersectAtASL` / `lineIntersectsSurfaces`), and spawn the mapped 30 mm ammo there at a reduced rate (e.g. 1 in 5 rounds, about 13 per second) with small random spread. Clients add tracer and sound locally. Tune the spread against the GAU-8 data in your fact-check (5 mil diameter, 80% circle).
- Turret gun (AH-64D M230): the barrel follows the gunner, not the nose. `ArmaBridgeExport.lua` reads the turret's angles from the helicopter's external model (`LoGetAircraftDrawArgumentValue`, export environment only) and adds them to `jet` as `gaz`/`gel`. Arma builds the barrel line from the airframe's attitude plus those angles, flies each round along it with gravity and the Arma ammo's own drag (`bridge_fnc_gunPath`, 805 m/s M789), and hands the impact to `bridge_strike.sqf`. DCS raises the barrel above the sight line to allow for drop, so following the barrel (not a straight sight line) lands where the gunner aimed. With no turret angles in the last 0.5 s, rounds are logged (`GUN_NO_AIM`), not placed. The model value numbers come from a one-time calibration log (header of `ArmaBridgeExport.lua`).
- Weapons in flight (`bridge_vis.sqf`): `wshot` carries the mapped Arma ammo; the server relays `wshot`/`wpos`/`wimp` to every screen, which draws the ammo's model along DCS's track (carried forward per frame), with glow and smoke trail while its motor burns. Launch, flight and gun sounds are played locally, late by distance / 343 m/s.
- Hits on the DCS aircraft: HitPart on the shadow (added on every machine, since it fires on the shooter's) gives where on the airframe a round struck; DCS sets off an explosion at that spot on the real aircraft, sized by the Arma round's `hit` or warhead's `indirectHit` (`hit` message `off`, `kind`, `hit`, `ind`, `exp`). `IncomingMissile` on the shadow sends `mwarn` (clock direction). DCS `cm` releases become Arma flares and chaff at the shadow.
- DCS laser: `jet` sight angles + laser state → Arma follows the line of sight to the first surface and places a `LaserTargetW` (and an ACE laser) on `dcs_laser_code`.
- Two crew: the extension keeps a seq tracker per Export.lua sender and lets one seat lead (`bridge_core::crew`); the other seat's turret and sight angles fill in. Lead passes after 2 s of silence.
- Stand-in smoothing: update age from DCS time stamps (`bridge_fnc_clockFit`), height re-sampled on Arma's ground at the predicted point, attitude eased (`bridge_fnc_smoothAxes`).
- Buildings: Arma buildings near the aircraft → `static` → placed in DCS where DCS has no scenery; DCS scenery near the aircraft → `bldg` → Arma logs the ones it lacks.
- Outbound collectors (run on a 0.2 s loop):
  - Laser: for each player with `laserTarget` not null, send `laser` with its position and the ACE laser code if ACE is loaded.
  - IR pointer: for players with `isIRLaserOn`, cast a ray from the weapon along its direction (`lineIntersectsSurfaces`) and send `ir` at the hit point.
  - Smoke: `Fired` event handler on players; when the ammo is a smoke class, wait until the grenade stops, then send `smoke` with the color from the class name.
  - Units: every soldier and vehicle within 5 km of the aircraft (nearest 200), one `unit` each, twice a second when it moved (one per fireteam was too coarse for the pod).
  - Statics: when the JTAC starts an attack (ACE action or addAction "Begin talk-on"), collect buildings and walls within 1.5 km of his laser or cursor and send up to ~40 `static` messages.

### 7.3 Client SQF (proxy jet)

- On the first `jet` message: `createVehicleLocal` of the proxy class (e.g. the Lordperal A-10C), `allowDamage false`, `enableSimulation false`. **VERIFY** that animations still play with simulation off; if not, leave simulation on and let it fly with an AI crew that's disabled.
- Every frame (`EachFrame` handler): predict the newest state forward by its age (`pos + vel × age`), then `setVelocityTransformation` from the previous display state to the predicted one. Target display latency under 100 ms.
- Animations: gear and flaps from `gear`/`flaps` with `animateSource`. Engine sound: looped `say3D` attached to the proxy if the model is silent.
- In-flight weapons: on `wshot`, `createSimpleObject` with the weapon's model, moved by `wpos` with the same interpolation; deleted on `wimp`.

### 7.4 AA damage (R6): open design problem

The smooth jet each player sees is a local copy that AI and missiles can't target. Candidate fixes, chosen in Phase 0:

1. **Server shadow jet.** A real vehicle on the server with an enemy-side AI crew (all AI disabled), damage handled by a `HandleDamage` handler that returns 0 and sends `hit`, positioned each frame from the jet state. Hidden from clients if hidden objects can still be locked; otherwise visible but placed under the local copy. **VERIFY** lockability.
2. **Scripted AA.** Arma AA units fire at a script-defined point; the server rolls hits from range and weapon. Less real, always works.

Start with 1 and fall back to 2.

---

### 7.5 JTAC tablet (R7)

Decision (12 Dec 2026): in-game only. Use **cTab 1erGTD** (Android device with Blue Force Tracking), optionally with **Better CAS Environment (BCE)** for its ATAK interface and 5-line/9-line tasking.

- **Getting the DCS jet on it.** The server shadow jet (§7.4) is a real BLUFOR vehicle with a crew and a callsign group (e.g. HAWG 11), so it should appear on Blue Force Tracking with no extra code. **VERIFY** in Phase 0 Test 7, including whether hiding it removes it from the tracker. Fallback: the bridge draws its own icon on the cTab map, using cTab's or BCE's marker hooks or a map-control `Draw` handler.
- **Marks.** The JTAC's laser spot and smoke become cTab markers when the bridge sends them to DCS (§7.2), so the JTAC sees on the tablet what the pilot is being given.
- **Enemies only once spotted.** No live OPFOR feed. A target appears on the tablet when the JTAC lases it or places a marker.
- **Performance.** BCE's own notes say its cTab ATAK view can cost 10–20 FPS because of marker rendering. Keep the bridge's own markers few.
- **Dependency risk.** Checked 15 Dec 2026: BCE is live on the Workshop (updated 4 Dec 2026). If it ever goes, plain cTab 1erGTD still covers R7.

## 8. Weapon map

Fill the DCS names from the Phase 0 log and the Arma classes from the config viewer for your mod set. The ones below are placeholders.

| DCS type (`getTypeName`) | Arma ammo class | Danger-close | Notes |
|---|---|---|---|
| GBU-12 | `Bo_GBU12_LGB` (vanilla) | private RED table | LGB, guides on the R3 laser in DCS |
| Mk-82 | `Bo_Mk82` (vanilla) | same class | |
| GBU-38 | Same as Mk-82 | same class | JDAM |
| GBU-31 / Mk-84 | Need a 2,000 lb class from the mod | private RED table | |
| AGM-65 (D/G/H/K) | Mod Maverick or vanilla AT missile | see analysis doc | |
| APKWS / Hydra 70 | Mod 70 mm rocket class | | |
| CBU-87 / CBU-97 | Mod cluster class, or several small HE impacts scattered | | |
| GAU-8 30 mm | 30 mm HE/API class of the proxy mod | private RED table; mind the ricochet fan | Gun mode, §7.2 |
| Unknown type | `Bo_Mk82` + log warning | | Never silently drop a weapon |

Stored in `weapon_map.json`, loaded by the DLL.

**Candidate lists (14 Dec 2026).** An `arma` value can list several classes split by `|`, for example `rhs_ammo_PGU13B_HE|rhs_ammo_30x173mm_GAU8_mixed|1000Rnd_Gatling_30mm_Plane_CAS_01_F`. The server SQF (`bridge_fnc_resolveAmmo`) uses the first one that exists in the loaded mods. A magazine name stands in for its ammo class, and nothing found means the fallback plus one `AMMO_MISSING` log line. Mod choice: **RHS USAF** first, because the group already runs RHS and Firewill's weapon pack (FIR AWS) is a 1.5 GB second weapon system (its page still loads, last updated May 2025, but Volume 4 noted a Steam guidelines banner on it). Vanilla A-164 Wipeout names come second. Only confirmed names are used: the RHS gun classes (ACE3 compat configs, RHS tracker) and the Wipeout magazines. GBU-31/Mk-84 and the CBUs stay TBD until the Volume 4 dump script runs in game.

---

## 9. Pilot's picture (R5)

1. **Matched terrain box** (§2, §4). Gets ridgelines, river, roads and town outline right.
2. **Stand-in statics** near the target (§6.3, §7.2). Gets the buildings used in the talk-on into DCS.
3. **Arma camera feed.** A second Arma client running as spectator, camera attached to the proxy jet and aimed at the JTAC's laser/mark (or the jet's nose). Stream it to the pilot's second monitor or tablet (Discord screen share or OBS). It's the true picture, because that's where the bombs land.
4. **Talk-on technique** (from the JTAC handbook): big to small, agreed unit of measure, read-backs, finish on a mark.

---

## 10. Build phases

| Phase | Deliverable | Done when |
|---|---|---|
| 0. Spikes | Eight throwaway tests: `net.dostring_in` state name; weapon tracking via `S_EVENT_SHOT` gives positions to impact; `Spot.createLaser` from a scripted proxy guides a GBU-12; `createVehicleLocal` proxy animates and interpolates smoothly; AA can lock a hidden server vehicle; arma-rs callback round-trip; shadow jet appears on cTab Blue Force Tracking; a flashing scripted IR beam works as the JTAC's strobe on NVGs | Each one has a yes/no answer written in this doc |
| 1. Terrain | Gori box in Arma (SRTM 1 arc-second + OSM via Terrain Builder/QGIS), `transform.json` from calibration | Under 5 m RMS on the landmarks |
| 2. Live jet (R1) | Export.lua → DLL → server → clients | Players see a smooth jet; under 100 ms display latency on LAN |
| 3. Weapons (R2) | Shot/pos/impact pipeline, weapon map, gun mode | GBU-12, Mk-82, Maverick, rockets and gun all land in Arma within 10 m of the transformed DCS impact |
| 4. JTAC marks (R3) | Laser, IR, smoke into DCS | Pilot guides a GBU-12 on the Arma JTAC's code; sees SPARKLE on NVGs |
| 5. Pilot's picture (R4, R5) | Unit mirroring, statics, camera feed | Pilot completes a full talk-on to a compound and attacks it |
| 6. AA (R6) | Shadow jet or scripted AA | A Stinger hit in Arma damages the jet in DCS |
| 7. Play | Full 9-line run with the group | Everyone wants to do it again |
| 8. Radios (R8) | SRS client steps R0–R7, [radio-srs.md](radio-srs.md) Part A | A night on SRS radios only, DCS pilot included |
| 9. Ride-along (R9) | Steps H0–H4, [radio-srs.md](radio-srs.md) Part B | Two players inserted, extracted and supported by a DCS helicopter |

Phases 2–4 already give you a real DCS pilot working your 9-lines.

---

## 11. Repository layout

As built (12 Dec 2026); the repo README has the full tree.

```
dcs-arma-bridge/
  core/                   Rust: transform, messages, weapon map (any OS, tested)
  extension/              Rust crate (arma-rs) → bridge_x64.dll (tested on Linux)
  dcs/
    bridge_ms.lua                  mission script
    Scripts/ArmaBridgeExport.lua   telemetry, chains Export.lua
    Scripts/Hooks/ArmaBridge.lua   hook-transport relay
    tests/test_lua.py              Lua against a fake DCS API
  arma/
    bridge/bridge_init.sqf         server + proxy jet (ports and rates in bridge_cfg)
    scenario/                      self-running training scenarios
    killhouse/                     randomized kill house (no DCS needed)
  config/
    transform.json, weapon_map.json, ops_graphics.json
  tools/
    calibrate.py, ops_graphics.py, scenario_gen.py, score.py
    killhouse_gen.py, killhouse_score.py
    replay.py             record / replay / synthetic CAS pass without DCS
  phase0/                 the seven Phase 0 tests
```

`replay.py` matters: record one real sortie's UDP traffic (or generate a synthetic pass), then develop the whole Arma side against it without needing the pilot online. Training add-ons built on the bridge: the scenario generator (no Zeus needed) and the scoring tool, which reads the `[SCN]` and `[BRG]` lines in the Arma RPT. Added 13 Dec 2026: the randomized kill house (`arma/killhouse/`), a stand-alone CQB trainer that logs `[KH]` lines and needs neither DCS nor the DLL.

---

## 12. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| DCS terrain differs from real-world data in the box | Talk-ons fail, impacts off | Phase 1 calibration; pick the box by checking DCS first |
| DCS update breaks scripts or export | Bridge down after a patch | Keep DCS-side code small; pin version notes; re-run Phase 0 tests after each DCS update |
| Proxy jet stutters in MP | Looks fake | Client-side interpolation + prediction; never move the jet from the server |
| AA can't target the proxy | R6 fails | Scripted AA fallback |
| Mod changes ammo class names | Wrong or no explosions | `weapon_map.json` + unknown-type fallback + log |
| Line-of-sight differs between games | Pilot sees a target that's hidden in Arma or the reverse | Camera feed; calibration height report; choose open target areas |
| UDP across the internet (not LAN) | Packet loss, NAT | v1 targets LAN or VPN (Tailscale/ZeroTier); seq numbers already handle loss |
| Passengers in a server-moved helicopter see jitter (R9) | Ride-along feels bad | Phase 0 Test 15; fall back to handing the helicopter's locality to a passenger ([radio-srs.md](radio-srs.md) B3) |
| SRS EAM is off or its protocol changes (R8) | Arma players can't reach the pilot | We host our own SRS server; pin the SRS version; stock SRS client in EAM as fallback (step R0) |
