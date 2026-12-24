/*
    bridge_init.sqf  -  Arma side of the DCS-Arma bridge, Phase 1 (design doc section 7)

    Setup:
      1. Load the @bridge mod (bridge_x64.dll built from extension/; BattlEye off).
      2. Copy config/transform.json, config/weapon_map.json, bridge_init.sqf,
         bridge_strike.sqf and bridge_vis.sqf into <mission>\bridge\.
      3. In init.sqf (runs on server and clients):
             [] execVM "bridge\bridge_init.sqf";
         Load it before the scenario so SCN logging finds bridge_fnc_notice.

    Server: starts the extension, receives DCS messages, spawns impacts and gun
    rounds, runs the optional AA shadow jet, sends the JTAC's laser / IR / smoke /
    notices to DCS, and writes [BRG] lines for tools/score.py.
    Every machine with a screen: draws the smoothed proxy jet.

    Untested in game: written while the PC was away. Phase 0 Tests 4-7 decide
    the settings marked VERIFY.
*/

// ------------------------------------------------------------------ settings
if (isNil "bridge_cfg") then {
    bridge_cfg = createHashMapFromArray [
        ["listen", 49500], ["dcs_host", "127.0.0.1"], ["dcs_port", 49501],
        ["rover", true],                                      // ROVER screen actions (bridge_rover.sqf; needs rover.json on the server)
        ["rover_items", []],                                  // item classes needed to open the stand-alone screen; [] = anyone
        ["rover_standalone", "auto"],                         // stand-alone screen: "auto" = only without cTab; true; false
        ["rover_fov", 0.25], ["rover_pip", 2],                // cTab pod camera: field of view, PiP mode (2 white hot, 7 black hot, 0 TV)
        ["rover_page", ""],                                   // page to LoadFile instead of the control's url (VERIFY), e.g. a mission's rover.html
        ["proxy_class", "B_Plane_CAS_01_dynamicLoadout_F"],   // what the jet looks like in Arma
        ["shadow", true],                                     // AA shadow jet (Test 5): VERIFY lockable
        ["shadow_class", "B_Plane_CAS_01_dynamicLoadout_F"],
        ["gun_rate", 13],                                     // spawned rounds per second (design 7.2)
        ["gun_spread_mil", 5],
        ["gun_ammo", "B_30mm_HE"],                            // used when weapon_map gives the fallback for the gun
        ["turret_rate", 10.4],                                // AH-64D M230: up to 625 rounds a minute
        ["turret_spread_mil", 5],                             // VERIFY against DCS once rounds land
        ["turret_muzzle_v", 805],                             // M789 HEDP, m/s (training/Apache Weapons Analysis.md section 2)
        ["turret_stale_s", 1.0],                              // stop placing rounds if turret angles are older than this (internet spikes: 1 s)
        ["turret_max_s", 6],                                  // longest flight followed before giving up
        ["laser_hz", 5],
        ["strobe_classes", ["ACE_IR_Strobe_Effect"]],         // attached-object classes that count as a lit strobe (ACE attach creates this class and attaches it to the unit)
        // next to this script: in the mission's bridge\ folder, or in the @long_haul mod (LH_root)
        ["strike_script", (missionNamespace getVariable ["LH_root", ""]) + "bridge\bridge_strike.sqf"],
        ["vis_script", (missionNamespace getVariable ["LH_root", ""]) + "bridge\bridge_vis.sqf"],   // weapons in flight, sounds, shadow hit reports (every machine)
        // DCS airframe -> [stand-in class, shadow class, callsign]; classes split by |, the first that
        // exists in the loaded mods wins. Anything not listed uses proxy_class / shadow_class / callsign.
        ["airframes", createHashMapFromArray [
            ["AH-64D_BLK_II", ["RHS_AH64D|B_Heli_Attack_01_dynamicLoadout_F", "RHS_AH64D|B_Heli_Attack_01_dynamicLoadout_F", "ATTACK 11"]],  // VERIFY RHS class name (job 17)
            ["A-10C_2", ["RHS_A10|B_Plane_CAS_01_dynamicLoadout_F", "RHS_A10|B_Plane_CAS_01_dynamicLoadout_F", "HAWG 11"]],                 // VERIFY RHS class name (job 17)
            ["A-10C", ["RHS_A10|B_Plane_CAS_01_dynamicLoadout_F", "RHS_A10|B_Plane_CAS_01_dynamicLoadout_F", "HAWG 11"]],
            // 4th field true = ride-along: one boardable Arma helicopter, no local stand-in (design/radio-srs.md B3).
            // DCS type names VERIFY (Mission Editor / HELLO line); RHS MELB class names VERIFY; vanilla MH-9 / AH-9 fall back.
            ["MH-6J", ["RHS_MELB_MH6M|B_Heli_Light_01_F", "RHS_MELB_MH6M|B_Heli_Light_01_F", "SWORD 11", true]],              // community mod (Tobsen, Eightball)
            ["OH58D", ["RHS_MELB_MH6M|B_Heli_Light_01_F", "RHS_MELB_MH6M|B_Heli_Light_01_F", "OUTLAW 41", true]],             // Kiowa shown as a Little Bird so players can ride, as the rival setup does
            ["AH-6J", ["RHS_MELB_AH6M|B_Heli_Light_01_dynamicLoadout_F", "RHS_MELB_AH6M|B_Heli_Light_01_dynamicLoadout_F", "SWORD 21", false]]
        ]],
        ["callsign", "HAWG 11"],
        ["dcs_map", "Caucasus"],                              // DCS map transform.json was calibrated for ("" = don't check)
        ["dll_min", "0.3.0"],                                 // oldest bridge_x64.dll these scripts work with (extension\Cargo.toml version)
        ["shadow_visible", false],                            // true: the shadow is the aircraft players see (if hidden ones can't be hit: job 17)
        // ride-along helicopters (design/radio-srs.md Part B): airframes with ride = true in the table above
        // laser safety zone (JP 3-09.3 Ch V, Fig V-13): a 20 deg fan at the target, 10 deg either side of the
        // target-to-designator line. A run-in inside it can make the bomb guide on the designator.
        ["laser_safety", true],
        ["laser_safety_deg", 10],
        ["laser_attack_deg", 60],                             // the optimal attack zone: 60 deg either side
        ["laser_safety_km", 10],                              // only aircraft inbound within this range
        ["laser_safety_every_s", 20],                         // at most one warning per designator this often
        ["ride", true],                                       // false: never make boardable helicopters
        ["ride_air_agl", 1.5],                                // above this (m) the doors are shut: nobody gets in or out
        ["ride_land_agl", 0.5],                               // below this and nearly still: landed, sat on Arma's ground
        ["ride_hold_s", 10],                                  // DCS silent this long with people aboard: the Arma crew lands it
        ["hit_rate", 30],                                     // most hits a second passed to DCS
        ["turret_clear_m", 12],                               // 30 mm rounds start this far out along the barrel (clear of the rotor)
        ["snd_delay", true],                                  // sounds arrive late by distance / 343 m/s
        ["snd_fly_every", 1],                                 // s between in-flight sound plays of a weapon
        ["snd_launch", createHashMap],                        // Arma ammo class -> sound file, overrides the config lookup
        ["sight_stale_s", 1.0],                               // drop the DCS laser spot if sight data is older than this
        ["laser_max_m", 10000],
        ["dcs_laser_code", 1688],                             // code of the DCS aircraft's laser spot in Arma
        ["cm_flare", "CMflareAmmo|kw:cmflare"],               // what a DCS flare becomes in Arma
        ["cm_chaff", "CMflare_Chaff_Ammo|kw:chaff"],
        ["cm_interval", 0.3],                                 // s between countermeasures of one release
        // buildings: the two maps' houses differ. Arma's buildings near the aircraft are sent to DCS
        // (placed there only where DCS has none); DCS's are compared with Arma's (BLDG_DCS_ONLY)
        ["bldg_sync", true],
        ["bldg_radius", 1500],
        ["bldg_every", 10],                                   // s between looks around the aircraft
        ["bldg_per_scan", 100],                               // most new buildings sent per look (20 a second)
        ["bldg_markers", false],                              // true: map marker on every DCS building Arma lacks
        // Arma's soldiers and vehicles mirrored in DCS, one for one, so the pilot sees them on his pod
        ["unit_mirror", true],
        ["unit_radius", 5000],                                // around the aircraft
        ["unit_max", 200],                                    // nearest first
        ["unit_hz", 2],                                       // looks a second
        ["unit_lead_s", 1.5],                                 // DCS steers toward where it will be this far ahead (match bridge_ms.lua)
        ["unit_keepalive", 3],                                // s between updates of a unit that isn't moving
        ["unit_civ", false],                                  // mirror civilians too (as red: DCS has no civilian soldiers)
        ["unit_min", 40],                                     // DCS busy (lag above unit_lag_hi): the cap drops toward this
        ["unit_lag_hi", 0.08],                                // s: DCS running this late = struggling (about 12 fps)
        ["unit_lag_lo", 0.04],                                // s: below this the cap grows back toward unit_max
        ["unit_solo_share", 0.75],                            // share of the cap for individual units; the rest: one per further squad
        // edge cases
        ["predict_max_s", 1.0],                               // never carry the aircraft forward more than this (pause, lost link)
        ["link_lost_s", 3],                                   // no update from DCS this long: LINK_LOST, everyone told
        ["gun_max_s", 20],                                    // gun "on" longer than this with no word from DCS: off (a missed stop)
        ["trust_stale_cal", false],                           // place turret rounds / the laser even if DCS says the calibration is stale
        ["smooth_tc", 0.08],
        ["smooth_rot_tc", 0.06]                               // attitude smoothing of the stand-in, s (tested: test_vis.py)
    ];
};

bridge_fnc_orient = {
    params ["_h", "_p", "_b"];
    private _dir   = [(sin _h) * (cos _p), (cos _h) * (cos _p), sin _p];
    private _up0   = [-(sin _h) * (sin _p), -(cos _h) * (sin _p), cos _p];
    private _right = [cos _h, -(sin _h), 0];
    private _up    = (_up0 vectorMultiply (cos _b)) vectorAdd (_right vectorMultiply (sin _b));
    [_dir, _up]
};

// predicted ASL position of the jet now, from a state array. The height is the DCS height above
// ground over Arma's ground at the PREDICTED point, so a helicopter moving low follows Arma's
// ground between updates instead of stepping at each one.
bridge_fnc_predict = {
    params ["_st", "_age"];
    _st params ["_seq", "_x", "_y", "_agl", "_h", "_p", "_b", "_vel"];
    private _pos = [_x + (_vel select 0) * _age, _y + (_vel select 1) * _age, 0];
    _pos set [2, (getTerrainHeightASL _pos) + ((_agl + (_vel select 2) * _age) max 0)];
    _pos
};

// weapons in flight, sounds and shadow hit reports: every machine
call compile preprocessFileLineNumbers (bridge_cfg getOrDefault ["vis_script", (missionNamespace getVariable ["LH_root", ""]) + "bridge\bridge_vis.sqf"]);
if (isNil "bridge_fnc_visShot") then { diag_log "[BRG] bridge_vis.sqf not found next to bridge_init.sqf"; };
// ROVER screen: the DCS pod picture for players (docs/design/rover.md)
call compile preprocessFileLineNumbers (bridge_cfg getOrDefault ["rover_script", (missionNamespace getVariable ["LH_root", ""]) + "bridge\bridge_rover.sqf"]);

// stand-in (0) or shadow (1) class for the DCS airframe in bridge_airframe (from hello)
bridge_fnc_classFor = {
    params ["_which"];
    private _def = bridge_cfg get (["proxy_class", "shadow_class"] select _which);
    private _e = (bridge_cfg getOrDefault ["airframes", createHashMap]) getOrDefault [missionNamespace getVariable ["bridge_airframe", ""], []];
    if (_e isEqualTo []) exitWith { _def };
    private _c = ((_e select _which) splitString "|") select { isClass (configFile >> "CfgVehicles" >> _x) };
    if (_c isEqualTo []) then { _def } else { _c select 0 }
};

// is the current DCS airframe a ride-along helicopter (4th field of its airframes entry)?
bridge_fnc_rideFor = {
    (bridge_cfg getOrDefault ["ride", true]) && {
        (((bridge_cfg getOrDefault ["airframes", createHashMap]) getOrDefault [missionNamespace getVariable ["bridge_airframe", ""], []]) param [3, false])
    }
};

// ride-along state from DCS height above ground (m), ground speed (m/s) and update age (s):
// "lost" (DCS silent too long), "landed", "low" (hovering near the ground: doors open) or "air"
bridge_fnc_rideState = {
    params ["_agl", "_spd", "_age", ["_land", 0.5], ["_air", 1.5], ["_hold", 10]];
    if (_age > _hold) exitWith { "lost" };
    if (_agl < _land && { _spd < 0.5 }) exitWith { "landed" };
    if (_agl < _air) exitWith { "low" };
    "air"
};

// where the aircraft is attacking from, against a ground laser (JP 3-09.3 Fig V-13).
// Positions [x, y(, z)]. Returns [offset deg between target->designator and target->aircraft, zone]
// with zone "safety" (inside +-safe), "attack" (inside +-attack) or "outside".
bridge_fnc_laserZone = {
    params ["_tgt", "_des", "_air", ["_safe", 10], ["_attack", 60]];
    private _bD = ((_des select 0) - (_tgt select 0)) atan2 ((_des select 1) - (_tgt select 1));
    private _bA = ((_air select 0) - (_tgt select 0)) atan2 ((_air select 1) - (_tgt select 1));
    private _off = abs ((((_bA - _bD) mod 360) + 540) mod 360 - 180);
    [_off, ["outside", ["attack", "safety"] select (_off <= _safe)] select (_off <= _attack)]
};

// DCS helicopters by type name (as the DLL's TAK feed decides it)
bridge_fnc_isRotary = {
    params ["_af"];
    private _a = toUpper _af;
    (["AH-64", "AH64", "UH-1", "UH1", "UH-60", "MH-60", "CH-47", "MI-8", "MI-24", "MI-28", "KA-50", "KA50", "SA342", "OH58", "OH-58", "OH-6", "AH-6", "MH-6", "AH6", "MH6"] findIf { (_a find _x) >= 0 }) >= 0
};

// where another DCS aircraft is now, from its last "air" entry [uid, cs, af, x, y, alt, heading, vel, received]:
// carried forward along its velocity, at most air_predict_s. Returns [ASL position, heading].
bridge_fnc_airPredict = {
    params ["_e", "_now", ["_max", 2]];
    _e params ["", "", "", "_x", "_y", "_alt", "_h", "_v", "_t"];
    private _age = ((_now - _t) max 0) min _max;
    [[_x + (_v select 0) * _age, _y + (_v select 1) * _age, _alt + (_v select 2) * _age], _h]
};

// how far ahead to carry a state: never more than predict_max_s, so a pause in DCS or a lost
// link leaves the aircraft where it was last seen instead of flying it off along its old velocity
bridge_fnc_age = {
    params ["_st"];
    ((time - (_st select 12)) max 0) min (bridge_cfg getOrDefault ["predict_max_s", 1.0])
};

// ------------------------------------------------------------------ server
if (isServer) then {
    bridge_log = {
        params ["_ev", ["_kv", []]];
        private _parts = _kv apply { format ["%1=%2", _x select 0, _x select 1] };
        diag_log text format ["[BRG]|%1|%2|%3", time toFixed 2, _ev, _parts joinString ";"];
    };

    call compile preprocessFileLineNumbers (bridge_cfg getOrDefault ["strike_script", (missionNamespace getVariable ["LH_root", ""]) + "bridge\bridge_strike.sqf"]);
    if (isNil "bridge_fnc_strike") exitWith { diag_log "[BRG] bridge_strike.sqf not found next to bridge_init.sqf"; };

    private _ver = ("bridge" callExtension ["version", []]) select 0;
    if (_ver == "") exitWith {
        diag_log "[BRG] bridge extension not loaded (check @bridge, BattlEye off)";
        ["DCS bridge NOT running: bridge_x64.dll didn't load. Start Arma with @bridge and BattlEye OFF."] remoteExec ["systemChat", 0, true];
    };
    // an older DLL (e.g. the public repo's release) loads fine but drops the newer messages
    // (buildings, unit lead points, turret and sight) without a word: say so up front
    private _vnum = { private _p = (_this splitString ".") apply { parseNumber _x }; while { count _p < 3 } do { _p pushBack 0 }; (_p select 0) * 1e6 + (_p select 1) * 1e3 + (_p select 2) };
    private _need = bridge_cfg getOrDefault ["dll_min", "0.3.0"];
    if ((_ver call _vnum) < (_need call _vnum)) then {
        ["SETUP", [["problem", format ["bridge_x64.dll is version %1; these scripts need %2 or newer", _ver, _need]], ["fix", "install the bridge-dll-windows build from the same repo as these scripts (install\Install Long Haul.bat checks this)"]]] call bridge_log;
        [format ["DCS bridge: bridge_x64.dll is version %1 but these scripts need %2. Some DCS data won't come across. Reinstall the DLL from the same repo.", _ver, _need]] remoteExec ["systemChat", 0, true];
    };
    private _r = ("bridge" callExtension ["init", [getMissionPath "", bridge_cfg get "listen", bridge_cfg get "dcs_host", bridge_cfg get "dcs_port"]]) select 0;
    ["INIT", [["ver", _ver], ["result", _r]]] call bridge_log;
    if ((_r select [0, 5]) == "error") then {
        // e.g. transform.json missing or broken, or the port already in use
        ["SETUP", [["problem", "DLL init: " + _r]]] call bridge_log;
        ["DCS bridge DLL couldn't start: " + _r] remoteExec ["systemChat", 0, true];
    };

    // tells the DLL Arma is reading what it sends: if this stops for 5 s (loading screen, long
    // stall) the DLL stops queueing DCS messages instead of replaying them all afterwards.
    // Per frame, not a scheduled loop: a busy server can hold scheduled scripts back for seconds.
    bridge_aliveNext = 0;
    if (!isNil "bridge_aliveEh") then { removeMissionEventHandler ["EachFrame", bridge_aliveEh] };
    bridge_aliveEh = addMissionEventHandler ["EachFrame", {
        if (diag_tickTime > bridge_aliveNext) then { bridge_aliveNext = diag_tickTime + 1; "bridge" callExtension ["alive", []] };
    }];

    bridge_jetState = [];
    bridge_dcsOffset = 1e9;      // min (local time - DCS ts): clock offset + best latency
    bridge_lastPv = 0;
    bridge_gunOn = false;
    bridge_gunTurret = false;
    bridge_gunAmmo = bridge_cfg get "gun_ammo";
    bridge_turret = [0, 0, -1e9];   // [azimuth, elevation, time received]: turret angles from the jet message
    bridge_sight = [0, 0, false, -1e9];   // [azimuth, elevation, laser on, time received]: DCS sight (TADS)
    bridge_visIds = createHashMap;  // DCS weapon id -> category, for weapons drawn in flight
    bridge_airframe = "";
    bridge_air = createHashMap;   // other DCS player aircraft by unit id -> [callsign, airframe, x, y, alt, heading, vel, received]
    bridge_airPV = [];            // the same, as [[uid, callsign, airframe, x, y, alt, heading, vel, received], ...] for every screen
    bridge_airPvAt = -1;
    bridge_hitWin = [0, 0];         // [window start, hits in it] for hit_rate
    bridge_bldgTypes = ["BUILDING", "HOUSE", "CHURCH", "CHAPEL", "FUEL STATION", "HOSPITAL", "TOWER", "LIGHTHOUSE", "VIEW-TOWER", "WATERTOWER", "BUNKER", "FORTRESS"];
    bridge_bldgSent = createHashMap;
    bridge_bldgN = 0;
    bridge_bldgDcsOnly = 0;
    bridge_calOk = true;              // false: DCS says the turret/sight calibration is stale or suspect
    bridge_lastUp = -1;               // DCS mission time from `mission`: going back = restart
    bridge_unitCap = bridge_cfg get "unit_max";
    bridge_gunSince = 0;
    bridge_net = [0, 0, 0];           // [largest gap between jet updates, gaps over 0.25 s, updates] since the last NET log
    bridge_seen = createHashMap;      // message types heard from DCS, for the setup check
    bridge_lastJetLog = 0;

    // a JSON string literal: quotes and backslashes escaped, control characters made spaces
    // (a callsign, player name or notice text with a " in it would otherwise break the whole message)
    bridge_fnc_jsonStr = {
        params ["_s"];
        private _o = [34];
        { if (_x == 34 || { _x == 92 }) then { _o pushBack 92; _o pushBack _x } else { _o pushBack ([_x, 32] select (_x < 32)) } } forEach toArray _s;
        _o pushBack 34;
        toString _o
    };
    bridge_fnc_send = {
        params ["_hash"];
        private _pairs = [];
        { _pairs pushBack format ["%1:%2", [_x] call bridge_fnc_jsonStr, if (_y isEqualType "") then { [_y] call bridge_fnc_jsonStr } else { str _y }] } forEach _hash;
        private _json = "{" + (_pairs joinString ",") + "}";
        private _res = ("bridge" callExtension ["send", [_json]]) select 0;
        if (_res != "ok") then {
            // the first failure of each kind, then every 100th: the DLL's reason and what was being sent
            bridge_sendFails = (missionNamespace getVariable ["bridge_sendFails", 0]) + 1;
            if (bridge_sendFails == 1 || { bridge_sendFails % 100 == 0 }) then {
                ["SEND_FAIL", [["n", bridge_sendFails], ["why", _res], ["msg", _json select [0, 120]]]] call bridge_log;
            };
        };
        _res
    };

    // used by scenario_run.sqf (rtb inject) and anything else that wants to tell the pilot
    bridge_fnc_notice = {
        params ["_text"];
        [createHashMapFromArray [["t", "notice"], ["text", _text]]] call bridge_fnc_send;
    };

    // smoke lands and burns; an illumination rocket opens high and drifts down
    bridge_fnc_spawnMarker = {
        params ["_ammo", "_x", "_y", "_mode"];
        private _h = [1, 400] select (_mode == "illum");
        private _o = createVehicle [_ammo, [_x, _y, _h], [], 0, "CAN_COLLIDE"];
        _o setVelocity [0, 0, [-1, -4.6] select (_mode == "illum")];   // 15 ft/s, TM 43-0001-30
        _o
    };

    bridge_shadowJet = objNull;
    // weapon_map "arma" may list candidates split by | ; the first that exists in the
    // loaded mods wins. A CfgMagazines name stands in for its ammo class. "kw:<text>"
    // searches every loaded CfgAmmo name for <text> (case and _ ignored; shortest name wins),
    // so a mod's real class is found without knowing it in advance. Nothing found:
    // use the fallback and log AMMO_MISSING once, so a wrong name never spawns nothing.
    bridge_ammoCache = createHashMap;
    bridge_fnc_ammoKw = {
        params ["_kw"];
        private _k = toLower ((_kw splitString "_- ") joinString "");
        private _hits = ("true" configClasses (configFile >> "CfgAmmo")) select {
            ((toLower ((configName _x splitString "_- ") joinString "")) find _k) >= 0
        } apply { configName _x };
        if (_hits isEqualTo []) exitWith { "" };
        ([_hits, [], { count _x }, "ASCEND"] call BIS_fnc_sortBy) select 0
    };
    bridge_fnc_resolveAmmo = {
        params ["_spec", ["_fallback", "Bo_Mk82"]];
        private _done = bridge_ammoCache getOrDefault [_spec, ""];
        if (_done != "") exitWith { _done };
        private _res = "";
        {
            if (_res == "") then {
                if (_x select [0, 3] == "kw:") exitWith { _res = [_x select [3]] call bridge_fnc_ammoKw; if (_res != "") then { ["AMMO_KW", [["kw", _x], ["found", _res]]] call bridge_log } };
                if (isClass (configFile >> "CfgAmmo" >> _x)) then {
                    _res = _x;
                } else {
                    if (isClass (configFile >> "CfgMagazines" >> _x)) then {
                        private _a = getText (configFile >> "CfgMagazines" >> _x >> "ammo");
                        if (isClass (configFile >> "CfgAmmo" >> _a)) then { _res = _a; };
                    };
                };
            };
        } forEach (_spec splitString "|");
        if (_res == "") then {
            _res = _fallback;
            ["AMMO_MISSING", [["spec", _spec], ["using", _fallback]]] call bridge_log;
        };
        bridge_ammoCache set [_spec, _res];
        _res
    };


    addMissionEventHandler ["ExtensionCallback", {
        params ["_name", "_fn", "_data"];
        if (_name != "bridge") exitWith {};
        private _d = parseSimpleArray _data;
        bridge_seen set [_fn, time];
        switch (_fn) do {
            case "jet": {
                private _ts = _d select 8;
                if (count bridge_jetState > 0) then {
                    private _gap = time - (bridge_jetState select 12);
                    bridge_net set [0, (bridge_net select 0) max _gap];
                    if (_gap > 0.25) then { bridge_net set [1, (bridge_net select 1) + 1]; };
                };
                bridge_net set [2, (bridge_net select 2) + 1];
                bridge_dcsOffset = bridge_dcsOffset min (time - _ts);
                // item 12, when there, is the turret [az, el]; keep it out of bridge_jetState so
                // index 12 there stays the receive time
                private _tur = _d param [12, []];
                if (count _tur == 2) then { bridge_turret = _tur + [time]; };
                private _sg = _d param [13, []];
                if (count _sg == 3) then { bridge_sight = _sg + [time]; };
                bridge_jetState = (_d select [0, 12]) + [time];
                if (time - bridge_lastPv > 0.05) then {
                    bridge_lastPv = time;
                    publicVariable "bridge_jetState";
                };
                if (time - bridge_lastJetLog > 5) then {
                    bridge_lastJetLog = time;
                    ["JET", [["x", (_d select 1) toFixed 1], ["y", (_d select 2) toFixed 1], ["agl", (_d select 3) toFixed 0], ["hdg", (_d select 4) toFixed 0]]] call bridge_log;
                };
            };
            case "wshot": {
                _d params ["_id", "_type", "_cat", "_x", "_y", "_agl", ["_ammo", ""], ["_mode", "impact"], ["_fb", false]];
                // draw it in flight on every screen (smoke, illumination and logged-only weapons have no body to draw)
                if (_ammo != "" && { !(_mode in ["gun", "none", "smoke", "illum"]) }) then {
                    private _a = [_ammo] call bridge_fnc_resolveAmmo;
                    private _p = [_x, _y, 0];
                    _p set [2, (getTerrainHeightASL _p) + _agl];
                    bridge_visIds set [_id, _cat];
                    [_id, _a, _cat, _p, [0, 0, 0]] remoteExecCall ["bridge_fnc_visShot", 0];
                };
                ["SHOT", [["id", _id], ["weapon", _type], ["cat", _cat], ["x", _x toFixed 1], ["y", _y toFixed 1], ["z", _agl toFixed 0]]] call bridge_log;
            };
            case "wpos": {
                _d params ["_id", "_x", "_y", "_agl", ["_vel", [0, 0, 0]]];
                if (_id in bridge_visIds) then {
                    private _p = [_x, _y, 0];
                    _p set [2, (getTerrainHeightASL _p) + _agl];
                    [_id, _p, _vel] remoteExecCall ["bridge_fnc_visPos", 0];
                };
            };
            case "wimp": {
                _d params ["_id", "_type", "_ammo", "_x", "_y", "_red", "_mode", "_fallback", ["_h", 0], ["_vel", [0, 0, 0]]];
                if (_id in bridge_visIds) then { bridge_visIds deleteAt _id; [_id] remoteExecCall ["bridge_fnc_visEnd", 0]; };
                private _at = [_x, _y, 0, objNull];            // x, y, height, what it hit
                switch (_mode) do {
                    case "gun";
                    case "none": {};
                    case "smoke";
                    case "illum": { [[_ammo, "SmokeShell"] call bridge_fnc_resolveAmmo, _x, _y, _mode] call bridge_fnc_spawnMarker };
                    default {
                        ([[_ammo] call bridge_fnc_resolveAmmo, _x, _y, _h, _vel] call bridge_fnc_strike) params ["_hit", "", "_obj", "_hh"];
                        _at = [_hit select 0, _hit select 1, _hh, _obj];
                    };
                };
                _at params ["_hx", "_hy", "_hh", "_obj"];
                ["IMPACT", [["id", _id], ["weapon", _type], ["ammo", _ammo], ["x", _hx toFixed 1], ["y", _hy toFixed 1], ["h", _hh toFixed 1],
                    ["on", [typeOf _obj, "ground"] select (isNull _obj)], ["dcs_x", _x toFixed 1], ["dcs_y", _y toFixed 1], ["red", _red], ["fallback", _fallback]]] call bridge_log;
            };
            case "gun": {
                _d params ["_on", "_type", "_ammo", "_fallback"];
                // A turret gun fires where the gunner looks. Its rounds are placed only while DCS is
                // sending turret angles (calibrated ArmaBridgeExport.lua); without them, walking rounds
                // along the nose could put them on friendlies, so they are logged only.
                private _turret = "M230" in (toUpper _type);
                private _aimed = (time - (bridge_turret select 2)) < (bridge_cfg getOrDefault ["turret_stale_s", 1.0])
                    && { bridge_calOk || { bridge_cfg get "trust_stale_cal" } };
                bridge_gunSince = time;
                bridge_gunTurret = _turret;
                bridge_gunOn = _on && { !_turret || _aimed };
                publicVariable "bridge_gunOn"; publicVariable "bridge_gunTurret";
                if (_turret && { _on } && { !_aimed }) then { ["GUN_NO_AIM", [["weapon", _type]]] call bridge_log; };
                if (!_fallback) then { bridge_gunAmmo = [_ammo, bridge_cfg get "gun_ammo"] call bridge_fnc_resolveAmmo; };
                publicVariable "bridge_gunAmmo";
                ["GUN", [["on", _on], ["weapon", _type], ["ammo", bridge_gunAmmo]]] call bridge_log;
            };
            case "rover": {
                // a piece of a pod picture from the pilot's PC (rover.rs); whole frames go to the players watching
                if (!isNil "bridge_fnc_roverIn") then { [_d] call bridge_fnc_roverIn; };
            };
            case "air": {
                // another player aircraft on the DCS server (server telemetry): logged once, drawn on every screen
                _d params ["_uid", "_cs", "_af", "_ax", "_ay", "_alt", "_ah", "_av"];
                if !(_uid in bridge_air) then { ["AIR", [["uid", _uid], ["callsign", _cs], ["airframe", _af]]] call bridge_log; };
                bridge_air set [_uid, [_cs, _af, _ax, _ay, _alt, _ah, _av, time]];
                // to every screen, at most 5 times a second for all of them together
                if (time - bridge_airPvAt > 0.2) then {
                    bridge_airPvAt = time;
                    bridge_airPV = (bridge_air toArray false) apply { [_x select 0] + (_x select 1) };
                    publicVariable "bridge_airPV";
                };
            };
            case "jetdead": {
                ["JETDEAD", [["cause", _d select 0]]] call bridge_log; bridge_gunOn = false; publicVariable "bridge_gunOn";
                // a ride-along helicopter lost in DCS is lost in Arma too, with what that means for anyone aboard
                if (!isNull bridge_shadowJet && { alive bridge_shadowJet } && { bridge_shadowJet getVariable ["bridge_ride", false] }) then {
                    ["RIDE_LOST", [["aboard", count ((crew bridge_shadowJet) - (bridge_shadowJet getVariable ["bridge_ownCrew", []]))]]] call bridge_log;
                    bridge_shadowJet setDamage 1;
                    bridge_rideDeadAt = time;
                };
            };
            case "hello": {
                private _af = _d select 2;
                _d params ["", "", "", "", ["_dver", ""], ["_cal", ""]];
                bridge_pilotName = _d select 1;              // the ROVER feed's name in cTab
                private _calOk = !(_cal in ["stale", "suspect"]);
                if (_calOk != bridge_calOk) then {
                    bridge_calOk = _calOk;
                    ["CAL", [["state", _cal], ["dcs", _dver], ["airframe", _af]]] call bridge_log;
                    if (!_calOk) then {
                        private _t = format ["%1 turret/TADS calibration is %2 (DCS %3): gun rounds and laser spot are NOT placed until it is redone", _af, _cal, _dver];
                        [_t] call bridge_fnc_notice;
                        [_t] remoteExecCall ["systemChat", 0];
                    };
                };
                if (_af != bridge_airframe) then {
                    // a different aircraft: nothing from the old one carries over
                    bridge_gunOn = false; publicVariable "bridge_gunOn";
                    bridge_turret = [0, 0, -1e9];
                    bridge_sight = [0, 0, false, -1e9];
                    bridge_airframe = _af;
                    publicVariable "bridge_airframe";                     // clients swap their stand-in
                    ["HELLO", [["pilot", _d select 1], ["airframe", _af], ["standin", 0 call bridge_fnc_classFor], ["shadow", 1 call bridge_fnc_classFor]]] call bridge_log;
                    if ((!isNull bridge_shadowJet && { typeOf bridge_shadowJet != (1 call bridge_fnc_classFor) || { (bridge_shadowJet getVariable ["bridge_ride", false]) != (call bridge_fnc_rideFor) } })
                        || { isNull bridge_shadowJet && { call bridge_fnc_rideFor } && { count bridge_jetState > 0 } }) then { [] spawn bridge_fnc_shadowMake; };
                };
            };
            case "mission": {
                _d params ["_map", ["_up", -1], ["_lag", 0]];
                // DCS mission restarted: its units, buildings and weapons are gone; send everything again
                if (_up >= 0 && { _up < bridge_lastUp - 5 }) then { call bridge_fnc_dcsRestart; };
                bridge_lastUp = _up;
                // DCS struggling: fewer mirrored units; doing fine: grow back
                private _cap = bridge_unitCap;
                if (_lag > (bridge_cfg get "unit_lag_hi")) then { _cap = (bridge_cfg get "unit_min") max (floor (_cap * 0.8)); };
                if (_lag < (bridge_cfg get "unit_lag_lo")) then { _cap = (bridge_cfg get "unit_max") min (_cap + 20); };
                if (_cap != bridge_unitCap) then {
                    ["UNIT_CAP", [["cap", _cap], ["was", bridge_unitCap], ["dcs_lag", _lag toFixed 3]]] call bridge_log;
                    bridge_unitCap = _cap;
                };
                if (_map != (missionNamespace getVariable ["bridge_dcsMap", ""])) then {
                    bridge_dcsMap = _map;
                    private _want = bridge_cfg getOrDefault ["dcs_map", ""];
                    private _ok = _want == "" || { _map == _want };
                    ["MAP", [["dcs", _map], ["calibrated_for", _want], ["ok", _ok]]] call bridge_log;
                    if (!_ok) then {
                        private _t = format ["DCS is on %1 but the bridge is calibrated for %2: positions will be wrong", _map, _want];
                        [_t] call bridge_fnc_notice;
                        [_t] remoteExecCall ["systemChat", 0];
                    };
                };
            };
            case "bldg": {
                // DCS's own buildings near the aircraft: the ones Arma has nothing at are where the
                // pilot sees cover (or a target) that isn't there for the people in Arma
                {
                    _x params ["_bx", "_by", "_bh"];
                    if ((nearestTerrainObjects [[_bx, _by], bridge_bldgTypes, 10, false, true]) isEqualTo []) then {
                        bridge_bldgDcsOnly = bridge_bldgDcsOnly + 1;
                        ["BLDG_DCS_ONLY", [["x", _bx toFixed 0], ["y", _by toFixed 0], ["h", _bh]]] call bridge_log;
                        if (bridge_cfg get "bldg_markers") then {
                            private _m = createMarker [format ["bridge_dcsb_%1", bridge_bldgDcsOnly], [_bx, _by]];
                            _m setMarkerTypeLocal "mil_box";      // local, then one global change sends it all
                            _m setMarkerColorLocal "ColorOrange";
                            _m setMarkerText format ["DCS bldg %1 m", _bh];
                        };
                    };
                } forEach _d;
            };
            case "cm": {
                // DCS released flares or chaff: put them in Arma's air at the shadow, where Arma's missiles look
                _d params ["_fl", "_ch"];
                ["CM", [["flare", _fl], ["chaff", _ch]]] call bridge_log;
                if (isNull bridge_shadowJet) exitWith {};
                [[bridge_cfg get "cm_flare", "CMflareAmmo"] call bridge_fnc_resolveAmmo, _fl, [bridge_cfg get "cm_chaff", "CMflare_Chaff_Ammo"] call bridge_fnc_resolveAmmo, _ch] spawn {
                    params ["_fa", "_fn", "_ca", "_cn"];
                    {
                        _x params ["_ammo", "_n"];
                        for "_i" from 1 to _n do {
                            if (isNull bridge_shadowJet) exitWith {};
                            private _v = bridge_shadowJet;
                            private _o = createVehicle [_ammo, ASLToAGL (getPosASL _v), [], 0, "CAN_COLLIDE"];
                            _o setPosASL ((getPosASL _v) vectorAdd [0, 0, -1.5]);
                            // out to one side and down, carried along with the aircraft
                            private _side = (vectorDir _v) vectorCrossProduct [0, 0, 1];
                            _o setVelocity ((velocity _v) vectorAdd (_side vectorMultiply ([-15, 15] select (_i % 2 == 0))) vectorAdd [0, 0, -10]);
                            _o setShotParents [_v, driver _v];
                            sleep (bridge_cfg get "cm_interval");
                        };
                    } forEach [[_fa, _fn], [_ca, _cn]];
                };
            };
        };
    }];

    // gun: walk rounds onto the ground along the nose (design 7.2), or for a turret gun,
    // fly them along the barrel (bridge_fnc_gunPath)
    [] spawn {
        private _gunStart = 0;
        private _impactSum = [0, 0, 0];
        private _n = 0;
        private _pathLogged = false;
        while { true } do {
            if (bridge_gunOn && { count bridge_jetState > 0 }) then {
                private _st = bridge_jetState;
                private _age = [_st] call bridge_fnc_age;
                private _from = [_st, _age] call bridge_fnc_predict;
                if (bridge_gunTurret) then {
                    // turret angles stopped coming mid-burst: stop placing rounds rather than guess
                    if ((time - (bridge_turret select 2)) > (bridge_cfg getOrDefault ["turret_stale_s", 1.0])) exitWith {};
                    bridge_turret params ["_az", "_el"];
                    private _bore = [_st select 4, _st select 5, _st select 6, _az, _el] call bridge_fnc_turretDir;
                    // scatter: tilt the barrel line by a random amount inside the spread cone
                    private _mil = (bridge_cfg getOrDefault ["turret_spread_mil", 5]) / 1000 / 2;
                    ([_bore] call bridge_fnc_perp) params ["_sd", "_upv"];
                    _bore = vectorNormalized ((_bore vectorAdd (_sd vectorMultiply (random [-_mil, 0, _mil]))) vectorAdd (_upv vectorMultiply (random [-_mil, 0, _mil])));
                    private _v0 = bridge_cfg getOrDefault ["turret_muzzle_v", 805];
                    // The round itself leaves the muzzle and flies in Arma: people near its path hear it
                    // crack past, and it stops at the first wall, vehicle or ground it really meets.
                    private _muz = _from vectorAdd (_bore vectorMultiply (bridge_cfg getOrDefault ["turret_clear_m", 12]));
                    private _o = createVehicle [bridge_gunAmmo, ASLToAGL _muz, [], 0, "CAN_COLLIDE"];
                    _o setPosASL _muz;
                    _o setVectorDirAndUp [_bore, ([_bore] call bridge_fnc_perp) select 1];
                    _o setVelocity ((_bore vectorMultiply _v0) vectorAdd (_st select 7));
                    if (!isNull bridge_shadowJet) then { _o setShotParents [bridge_shadowJet, driver bridge_shadowJet]; };
                    // where it should come down (Arma terrain only), for the log and the burst summary
                    private _path = [_muz, _bore, _v0, _st select 7, bridge_gunAmmo, bridge_cfg getOrDefault ["turret_max_s", 6]] call bridge_fnc_gunPath;
                    if (count _path > 0) then {
                        _path params ["_hit", "_vImp", "_tof"];
                        _impactSum = _impactSum vectorAdd _hit; _n = _n + 1;
                        if (!_pathLogged) then {
                            _pathLogged = true;
                            ["GUN_PATH", [["az", _az toFixed 1], ["el", _el toFixed 1], ["range", (_from distance _hit) toFixed 0], ["tof", _tof toFixed 2],
                                ["x", (_hit select 0) toFixed 1], ["y", (_hit select 1) toFixed 1]]] call bridge_log;
                        };
                    };
                } else {
                    ([_st select 4, _st select 5, 0] call bridge_fnc_orient) params ["_dir"];
                    private _to = _from vectorAdd (_dir vectorMultiply 4000);
                    private _hit = terrainIntersectAtASL [_from, _to];
                    if !(_hit isEqualTo [0, 0, 0]) then {
                        private _range = _from distance _hit;
                        private _sigma = _range * (bridge_cfg get "gun_spread_mil") / 1000 / 2;
                        // scatter across the line of fire, so a shallow pass gives a long, narrow pattern
                        private _off = [2 * random [-_sigma, 0, _sigma], 2 * random [-_sigma, 0, _sigma]];
                        ([bridge_gunAmmo, _hit select 0, _hit select 1, 0, _dir vectorMultiply 600, _off] call bridge_fnc_strike) params ["_at"];
                        _impactSum = _impactSum vectorAdd _at; _n = _n + 1;
                    };
                };
                if (_gunStart == 0) then { _gunStart = time; };
            } else {
                if (_n > 0) then {
                    private _c = _impactSum vectorMultiply (1 / _n);
                    ["IMPACT", [["id", "gun"], ["weapon", ["GAU8_burst", "M230_burst"] select bridge_gunTurret], ["ammo", bridge_gunAmmo], ["x", (_c select 0) toFixed 1], ["y", (_c select 1) toFixed 1], ["rounds", _n], ["dur", (time - _gunStart) toFixed 1]]] call bridge_log;
                };
                _impactSum = [0, 0, 0]; _n = 0; _gunStart = 0; _pathLogged = false;
            };
            sleep (1 / ([bridge_cfg get "gun_rate", bridge_cfg getOrDefault ["turret_rate", 10.4]] select bridge_gunTurret));
        };
    };

    // A DCS aircraft running in along a ground laser's line: warn the pilot (DCS notice) and the designator.
    bridge_laserWarned = createHashMap;   // designator name -> time of last warning
    bridge_fnc_laserSafety = {
        params ["_u", "_tgt", "_code"];
        if (count bridge_jetState == 0 || { time - (bridge_jetState select 12) > 2 }) exitWith {};
        private _st = bridge_jetState;
        private _air = [_st select 1, _st select 2];
        private _vel = _st select 7;
        private _to = [(_tgt select 0) - (_air select 0), (_tgt select 1) - (_air select 1)];
        private _dist = vectorMagnitude (_to + [0]);
        private _gs = vectorMagnitude [_vel select 0, _vel select 1, 0];
        // inbound: within range, moving, and closing on the target
        if (_dist > 1000 * (bridge_cfg get "laser_safety_km") || { _gs < 15 } || { ((_vel select 0) * (_to select 0) + (_vel select 1) * (_to select 1)) <= 0 }) exitWith {};
        ([_tgt, getPosASL _u, _air, bridge_cfg get "laser_safety_deg", bridge_cfg get "laser_attack_deg"] call bridge_fnc_laserZone) params ["_off", "_zone"];
        if (_zone != "safety") exitWith {};
        private _id = name _u;
        if (time - (bridge_laserWarned getOrDefault [_id, -1e9]) < (bridge_cfg get "laser_safety_every_s")) exitWith {};
        bridge_laserWarned set [_id, time];
        private _cs = ((bridge_cfg getOrDefault ["airframes", createHashMap]) getOrDefault [bridge_airframe, []]) param [2, bridge_cfg get "callsign"];
        [format ["LASER SAFETY ZONE: you're running in along %1's laser line (%2 deg off it, code %3). A laser-guided weapon may guide on the designator. Change your attack heading.", _id, round _off, _code]] call bridge_fnc_notice;
        [format ["%1 is inbound along your laser line (%2 deg off it). Inside the 10 deg safety zone: call ABORT or give a new attack heading.", _cs, round _off]] remoteExecCall ["hint", _u];
        ["LASER_SAFETY", [["designator", _id], ["offset", round _off], ["range", round _dist], ["code", _code]]] call bridge_log;
    };

    // outbound: laser and IR spots of every player, smoke, at laser_hz
    bridge_laserOn = createHashMap;
    bridge_irOn = createHashMap;
    [] spawn {
        while { true } do {
            {
                private _u = _x;
                private _id = name _u;
                private _lt = laserTarget _u;
                if (!isNull _lt) then {
                    private _p = getPosASL _lt;
                    // ACE sets ace_laser_code (on the unit, or the vehicle it lases from) only once the code is changed;
                    // until then the laser is on ACE_DEFAULT_LASER_CODE (1111, ace_laser XEH_preInit). Without ACE: the scenario's code.
                    private _code = _u getVariable ["ace_laser_code", (vehicle _u) getVariable ["ace_laser_code",
                        missionNamespace getVariable ["ACE_DEFAULT_LASER_CODE", if (isNil "SCN_S") then { 1688 } else { SCN_S get "laser_code" }]]];
                    [createHashMapFromArray [["t", "laser"], ["id", _id], ["x", _p select 0], ["y", _p select 1], ["h", ((_p select 2) - (getTerrainHeightASL _p)) max 0], ["code", _code]]] call bridge_fnc_send;
                    bridge_laserOn set [_id, true];
                    if (bridge_cfg getOrDefault ["laser_safety", true]) then { [_u, _p, _code] call bridge_fnc_laserSafety; };
                } else {
                    if (bridge_laserOn getOrDefault [_id, false]) then {
                        [createHashMapFromArray [["t", "laseroff"], ["id", _id]]] call bridge_fnc_send;
                        bridge_laserOn set [_id, false];
                    };
                };
                if (_u isIRLaserOn (currentWeapon _u)) then {
                    private _from = eyePos _u;
                    private _to = _from vectorAdd ((_u weaponDirection (currentWeapon _u)) vectorMultiply 3000);
                    private _hits = lineIntersectsSurfaces [_from, _to, _u, objNull, true, 1];
                    if (count _hits > 0) then {
                        private _p = (_hits select 0) select 0;
                        [createHashMapFromArray [["t", "ir"], ["id", _id], ["x", _p select 0], ["y", _p select 1], ["h", ((_p select 2) - (getTerrainHeightASL _p)) max 0]]] call bridge_fnc_send;
                        bridge_irOn set [_id, true];
                    };
                } else {
                    if (bridge_irOn getOrDefault [_id, false]) then {
                        [createHashMapFromArray [["t", "iroff"], ["id", _id]]] call bridge_fnc_send;
                        bridge_irOn set [_id, false];
                    };
                };
            } forEach (allPlayers - entities "HeadlessClient_F");
            sleep (1 / (bridge_cfg get "laser_hz"));
        };
    };

    // IR strobe (Volume 10 s7): the JTAC's own position marked for the pilot.
    // ON when the player has an ACE-attached strobe (class in strobe_classes) or has switched the
    // scroll-wheel strobe on. Refreshed at 1 Hz with the current position; DCS drops it after 4 s of silence.
    // Only on request, or for danger close. The scroll-wheel actions are added in the client section below.
    bridge_strobeOn = createHashMap;
    bridge_fnc_strobeMode = {
        params ["_u"];
        private _m = _u getVariable ["bridge_strobe", ""];
        if (_m == "") then {
            private _cls = bridge_cfg getOrDefault ["strobe_classes", []];
            if (((attachedObjects _u) findIf { (typeOf _x) in _cls }) >= 0) then { _m = "flash" };
        };
        _m
    };
    [] spawn {
        while { true } do {
            {
                private _u = _x;
                private _id = name _u;
                private _m = [_u] call bridge_fnc_strobeMode;
                if (alive _u && _m != "") then {
                    private _p = getPosWorld _u;
                    [createHashMapFromArray [["t", "strobe"], ["id", _id], ["x", _p select 0], ["y", _p select 1], ["mode", _m]]] call bridge_fnc_send;
                    if !(bridge_strobeOn getOrDefault [_id, false]) then {
                        bridge_strobeOn set [_id, true];
                        ["STROBE", [["id", _id], ["on", 1], ["x", (_p select 0) toFixed 1], ["y", (_p select 1) toFixed 1]]] call bridge_log;
                    };
                } else {
                    if (bridge_strobeOn getOrDefault [_id, false]) then {
                        [createHashMapFromArray [["t", "strobeoff"], ["id", _id]]] call bridge_fnc_send;
                        bridge_strobeOn set [_id, false];
                        ["STROBE", [["id", _id], ["on", 0]]] call bridge_log;
                    };
                };
            } forEach (allPlayers - entities "HeadlessClient_F");
            sleep 1;
        };
    };

    // smoke grenades and 40 mm smoke from players -> DCS smoke when they settle
    bridge_fnc_watchSmoke = {
        params ["_unit"];
        _unit addEventHandler ["Fired", {
            params ["_u", "_w", "_m", "_mode", "_ammo", "_mag", "_proj"];
            private _a = toLower _ammo;
            if ((_a find "smoke") < 0) exitWith {};
            private _color = switch (true) do {
                case ((_a find "green") > -1): { "green" };
                case ((_a find "red") > -1): { "red" };
                case ((_a find "orange") > -1): { "orange" };
                case ((_a find "blue") > -1): { "blue" };
                default { "white" };
            };
            [_proj, _color] spawn {
                params ["_proj", "_color"];
                private _last = getPosASL _proj;
                sleep 1;
                while { alive _proj && { (vectorMagnitude velocity _proj) > 0.5 } } do { _last = getPosASL _proj; sleep 0.5; };
                if (alive _proj) then { _last = getPosASL _proj; };
                [createHashMapFromArray [["t", "smoke"], ["x", _last select 0], ["y", _last select 1], ["color", _color]]] call bridge_fnc_send;
                ["SMOKE", [["color", _color], ["x", (_last select 0) toFixed 1], ["y", (_last select 1) toFixed 1]]] call bridge_log;
            };
        }];
    };
    [] spawn {
        private _done = [];
        while { true } do {
            { if !(_x in _done) then { [_x] call bridge_fnc_watchSmoke; _done pushBack _x; }; } forEach (allPlayers - entities "HeadlessClient_F");
            sleep 5;
        };
    };

    // AA shadow (design 7.4, Phase 0 Test 5): a real aircraft of the right kind (a helicopter for
    // the Apache) that Arma's AI, small arms and missiles shoot at. Every hit is passed to DCS as a
    // small explosion at the same spot on the real aircraft, sized by what hit it.
    bridge_fnc_shadowHit = {
        // runs on the server; sent by bridge_fnc_shadowEH from the shooter's machine
        params ["_off", "_cls", "_hit", "_ind", "_rng", "_exp", ["_direct", true], ["_by", ""]];
        if (time - (bridge_hitWin select 0) > 1) then { bridge_hitWin = [time, 0]; };
        if ((bridge_hitWin select 1) >= (bridge_cfg get "hit_rate")) exitWith {};
        bridge_hitWin set [1, (bridge_hitWin select 1) + 1];
        bridge_lastHitPart = [_cls, time];
        private _kind = [getText (configFile >> "CfgAmmo" >> _cls >> "simulation")] call bridge_fnc_hitKind;
        [createHashMapFromArray [["t", "hit"], ["off", _off apply { round (_x * 10) / 10 }], ["kind", _kind], ["ammo", _cls],
            ["hit", _hit], ["ind", _ind], ["rng", _rng], ["exp", _exp]]] call bridge_fnc_send;
        ["JET_HIT", [["by", _by], ["ammo", _cls], ["kind", _kind], ["fwd", (_off select 0) toFixed 1], ["right", (_off select 1) toFixed 1], ["up", (_off select 2) toFixed 1], ["direct", _direct]]] call bridge_log;
    };
    bridge_lastHitPart = ["", -1e9];
    bridge_lastFallback = createHashMap;

    bridge_fnc_shadowMake = {
        if (!isNull bridge_shadowJet) then {
            private _old = bridge_shadowJet;
            bridge_shadowJet = objNull;
            // only its own AI crew is deleted: anyone riding is put out first
            private _own = _old getVariable ["bridge_ownCrew", crew _old];
            { moveOut _x } forEach ((crew _old) - _own);
            { deleteVehicle _x } forEach _own;
            deleteVehicle _old;
        };
        private _ride = call bridge_fnc_rideFor;
        if (!(bridge_cfg get "shadow") && { !_ride }) exitWith {};
        private _st = bridge_jetState;
        private _grp = createGroup [west, true];
        private _cls = 1 call bridge_fnc_classFor;
        private _v = createVehicle [_cls, [_st select 1, _st select 2, 1000], [], 0, "FLY"];
        if (isNull _v) exitWith {
            ["SETUP", [["problem", format ["shadow class %1 can't be created (not in this mod set): Arma AA has nothing to shoot at", _cls]]]] call bridge_log;
        };
        createVehicleCrew _v;
        (crew _v) joinSilent _grp;
        private _cs = ((bridge_cfg getOrDefault ["airframes", createHashMap]) getOrDefault [bridge_airframe, []]) param [2, bridge_cfg get "callsign"];
        _grp setGroupIdGlobal [_cs];
        { _x disableAI "ALL"; _x allowDamage false; } forEach crew _v;
        _v setVariable ["bridge_ownCrew", crew _v];
        if (_ride) then {
            // a real, visible, boardable helicopter: nobody in Arma flies it, passengers ride the benches
            _v lockDriver true;
            { _v lockTurret [_x, true] } forEach (allTurrets [_v, false]);   // crew turrets; bench (FFV) seats stay open. VERIFY on the MELB
            _v setVariable ["bridge_ride", true, true];
            _v addEventHandler ["GetOut", {
                params ["_veh", "_role", "_unit"];
                // the doors are shut in the air (lockCargo); this catches anything that slips past
                if (alive _veh && { _veh getVariable ["bridge_rideAir", false] } && { alive _unit }) then {
                    [_unit, _veh] remoteExecCall ["moveInAny", _unit];        // the unit's own machine does it
                    ["Wait for the helicopter to land."] remoteExecCall ["hint", _unit];
                };
            }];
        } else {
            if !(bridge_cfg get "shadow_visible") then { _v hideObjectGlobal true; };   // VERIFY Test 5 / job 17: still hit and locked when hidden?
        };
        // HitPart fires on the shooter's machine: add it everywhere, also for players who join later
        [_v] remoteExecCall ["bridge_fnc_shadowEH", 0, _v];
        // Blast damage with no HitPart for it (e.g. a proximity-fused missile going off nearby):
        // pass it on at the centre, sized by the warhead. Direct hits come through HitPart.
        _v addEventHandler ["HandleDamage", {
            params ["_unit", "_sel", "_dmg", "_src", "_proj"];
            if (_dmg > 0.01 && { _sel == "" } && { _proj != "" } && { time - (bridge_lastFallback getOrDefault [_proj, -1e9]) > 0.3 }) then {
                bridge_lastFallback set [_proj, time];
                // a shooter on another machine reports its HitPart a moment later: wait for it
                [_proj, typeOf _src, time] spawn {
                    params ["_proj", "_by", "_t0"];
                    sleep 0.3;
                    bridge_lastHitPart params ["_c", "_t"];
                    if (_c == _proj && { _t > _t0 - 0.3 }) exitWith {};
                    private _a = configFile >> "CfgAmmo" >> _proj;
                    [[0, 0, 0], _proj, getNumber (_a >> "hit"), getNumber (_a >> "indirectHit"), getNumber (_a >> "indirectHitRange"),
                        getNumber (_a >> "explosive"), false, _by] call bridge_fnc_shadowHit;
                };
            };
            0
        }];
        // a guided missile launched at it: the crew in DCS gets a launch warning with its direction
        _v addEventHandler ["IncomingMissile", {
            params ["_target", "_ammo", "_shooter"];
            private _clock = if (isNull _shooter) then { 12 } else { [_target getRelDir _shooter] call bridge_fnc_clock };
            [createHashMapFromArray [["t", "mwarn"], ["clock", _clock], ["ammo", _ammo]]] call bridge_fnc_send;
            ["MISSILE", [["ammo", _ammo], ["by", typeOf _shooter], ["clock", _clock], ["range", round (_target distance _shooter)]]] call bridge_log;
        }];
        bridge_shadowJet = _v;
        publicVariable "bridge_shadowJet";
        ["SHADOW", [["class", typeOf _v], ["airframe", bridge_airframe], ["callsign", _cs], ["ride", _ride]]] call bridge_log;
    };

    bridge_rideLost = false;
    bridge_rideDeadAt = -1;
    bridge_rideRemake = false;
    if ((bridge_cfg get "shadow") || { bridge_cfg getOrDefault ["ride", true] }) then {
        [] spawn {
            waitUntil { sleep 0.5; count bridge_jetState > 0 };
            call bridge_fnc_shadowMake;
            addMissionEventHandler ["EachFrame", {
                if (count bridge_jetState == 0) exitWith {};
                private _st = bridge_jetState;
                // a ride-along helicopter lost in DCS: a new one once DCS is flying again (fresh updates after the loss)
                if (!isNull bridge_shadowJet && { !alive bridge_shadowJet }) exitWith {
                    if (!bridge_rideRemake && { bridge_rideDeadAt >= 0 } && { (_st select 12) > bridge_rideDeadAt + 3 }) then {
                        bridge_rideRemake = true;
                        [] spawn { call bridge_fnc_shadowMake; bridge_rideDeadAt = -1; bridge_rideRemake = false; };
                    };
                };
                if (isNull bridge_shadowJet) exitWith {};
                private _v = bridge_shadowJet;
                private _p = [_st, [_st] call bridge_fnc_age] call bridge_fnc_predict;
                ([_st select 4, _st select 5, _st select 6] call bridge_fnc_orient) params ["_dir", "_up"];
                if (_v getVariable ["bridge_ride", false]) exitWith {
                    private _vel = _st select 7;
                    private _state = [_st select 3, vectorMagnitude [_vel select 0, _vel select 1, 0], time - (_st select 12),
                        bridge_cfg get "ride_land_agl", bridge_cfg get "ride_air_agl", bridge_cfg get "ride_hold_s"] call bridge_fnc_rideState;
                    if (_state == "lost") exitWith {
                        // DCS went quiet with people aboard: the Arma crew puts it down where it is, never drops it
                        if (!bridge_rideLost) then {
                            bridge_rideLost = true;
                            { _x enableAI "ALL" } forEach (_v getVariable ["bridge_ownCrew", []]);
                            private _pad = createVehicle ["Land_HelipadEmpty_F", [(getPosATL _v) select 0, (getPosATL _v) select 1, 0], [], 0, "CAN_COLLIDE"];
                            _v setVariable ["bridge_ridePad", _pad];
                            _v land "LAND";                                  // VERIFY: lands at the nearest pad
                            _v setVariable ["bridge_rideAir", false, true];
                            _v lockCargo false;
                            ["RIDE_HOLD", [["aboard", count ((crew _v) - (_v getVariable ["bridge_ownCrew", []]))]]] call bridge_log;
                        };
                    };
                    if (bridge_rideLost) then {
                        // DCS is back: the pilot has it again
                        bridge_rideLost = false;
                        { _x disableAI "ALL" } forEach (_v getVariable ["bridge_ownCrew", []]);
                        deleteVehicle (_v getVariable ["bridge_ridePad", objNull]);
                        ["RIDE_RESUME", []] call bridge_log;
                    };
                    private _air = _state == "air";
                    if (_air != (_v getVariable ["bridge_rideAir", false])) then {
                        _v setVariable ["bridge_rideAir", _air, true];
                        _v lockCargo _air;
                    };
                    if (_state == "landed") then {
                        // on Arma's ground, whatever the small height difference between the two games
                        private _g = [_p select 0, _p select 1, 0];
                        _v setPosATL _g;
                        _v setVectorDirAndUp [_dir, surfaceNormal _g];
                        _v setVelocity [0, 0, 0];
                    } else {
                        _v setPosASL _p;
                        _v setVectorDirAndUp [_dir, _up];
                        _v setVelocity _vel;
                    };
                };
                _v setPosASL _p;
                _v setVectorDirAndUp [_dir, _up];
                _v setVelocity (_st select 7);
            }];
        };
    };

    // The DCS aircraft's own laser (AH-64D TADS): where its line of sight meets the first wall,
    // vehicle or ground in Arma, a laser spot on dcs_laser_code that Arma's laser seekers and the
    // AI pilot can use. ACE gets it through its own laser system too.
    bridge_dcsLaser = objNull;
    bridge_dcsLaserLine = [];
    bridge_dcsLaserAce = "";
    [] spawn {
        private _lastLog = 0;
        while { true } do {
            sleep (1 / (bridge_cfg get "laser_hz"));
            bridge_sight params ["_az", "_el", "_las", "_t"];
            private _pt = [];
            if (_las && { time - _t < (bridge_cfg get "sight_stale_s") } && { count bridge_jetState > 0 }
                && { bridge_calOk || { bridge_cfg get "trust_stale_cal" } }) then {
                private _st = bridge_jetState;
                private _from = [_st, [_st] call bridge_fnc_age] call bridge_fnc_predict;
                private _dir = [_st select 4, _st select 5, _st select 6, _az, _el] call bridge_fnc_turretDir;
                private _to = _from vectorAdd (_dir vectorMultiply (bridge_cfg get "laser_max_m"));
                private _hits = lineIntersectsSurfaces [_from, _to, bridge_shadowJet, missionNamespace getVariable ["bridge_proxy", objNull], true, 1, "GEOM", "FIRE"];
                _pt = if (_hits isEqualTo []) then { terrainIntersectAtASL [_from, _to] } else { (_hits select 0) select 0 };
                if (_pt isEqualTo [0, 0, 0]) then { _pt = []; };
                if (count _pt > 0) then {
                    bridge_dcsLaserLine = [_from, _dir];
                    publicVariable "bridge_dcsLaserLine";
                };
            };
            if (count _pt > 0) then {
                if (isNull bridge_dcsLaser) then {
                    bridge_dcsLaser = createVehicle ["LaserTargetW", ASLToAGL _pt, [], 0, "CAN_COLLIDE"];
                    bridge_dcsLaser setVariable ["ace_laser_code", bridge_cfg get "dcs_laser_code", true];
                    if (!isNil "ace_laser_fnc_laserOn" && { !isNull bridge_shadowJet }) then {
                        // ACE asks the method for the beam each time it looks; it is the DCS sight line
                        bridge_dcsLaserAce = [bridge_shadowJet, bridge_shadowJet, { missionNamespace getVariable ["bridge_dcsLaserLine", [[0, 0, 0], [0, 0, -1]]] },
                            missionNamespace getVariable ["ACE_DEFAULT_LASER_WAVELENGTH", 1550], bridge_cfg get "dcs_laser_code", 1] call ace_laser_fnc_laserOn;
                    };
                    ["DCS_LASE", [["on", true], ["x", (_pt select 0) toFixed 1], ["y", (_pt select 1) toFixed 1], ["h", ((_pt select 2) - (getTerrainHeightASL _pt)) toFixed 1], ["code", bridge_cfg get "dcs_laser_code"]]] call bridge_log;
                    _lastLog = time;
                } else {
                    bridge_dcsLaser setPosASL _pt;
                    if (time - _lastLog > 5) then {
                        _lastLog = time;
                        ["DCS_LASE", [["on", true], ["x", (_pt select 0) toFixed 1], ["y", (_pt select 1) toFixed 1], ["h", ((_pt select 2) - (getTerrainHeightASL _pt)) toFixed 1]]] call bridge_log;
                    };
                };
            } else {
                if (!isNull bridge_dcsLaser) then {
                    deleteVehicle bridge_dcsLaser;
                    if (bridge_dcsLaserAce != "" && { !isNil "ace_laser_fnc_laserOff" }) then { [bridge_dcsLaserAce] call ace_laser_fnc_laserOff; bridge_dcsLaserAce = ""; };
                    ["DCS_LASE", [["on", false]]] call bridge_log;
                };
            };
        };
    };

    // Arma's buildings near the aircraft, to DCS (bridge_ms.lua C.static places each where DCS has none)
    [] spawn {
        while { true } do {
            sleep (bridge_cfg get "bldg_every");
            if ((bridge_cfg get "bldg_sync") && { count bridge_jetState > 0 }) then {
                private _c = [bridge_jetState, 0] call bridge_fnc_predict;
                private _sent = 0;
                {
                    if (_sent >= (bridge_cfg get "bldg_per_scan")) exitWith {};
                    private _k = str _x;
                    if !(_k in bridge_bldgSent) then {
                        bridge_bldgSent set [_k, true];
                        (boundingBoxReal _x) params ["_a", "_b"];
                        private _dx = abs ((_b select 0) - (_a select 0));
                        private _dy = abs ((_b select 1) - (_a select 1));
                        private _dz = abs ((_b select 2) - (_a select 2));
                        if (_dz >= 3) then {
                            private _kind = switch (true) do {
                                case (_dz > 15 && { _dx * _dy < 100 }): { "tower" };
                                case (_dx * _dy > 150): { "bldg_large" };
                                default { "bldg_small" };
                            };
                            private _p = getPosASL _x;
                            bridge_bldgN = bridge_bldgN + 1;
                            [createHashMapFromArray [["t", "static"], ["id", bridge_bldgN], ["kind", _kind], ["x", _p select 0], ["y", _p select 1],
                                ["hdg", round getDir _x], ["len", round (_dx max _dy)], ["wid", round (_dx min _dy)], ["hgt", round _dz]]] call bridge_fnc_send;
                            _sent = _sent + 1;
                            sleep 0.05;
                        };
                    };
                } forEach (nearestTerrainObjects [_c, bridge_bldgTypes, bridge_cfg get "bldg_radius", true, true]);
                if (_sent > 0) then { ["BLDG_SENT", [["new", _sent], ["total", bridge_bldgN], ["dcs_only_so_far", bridge_bldgDcsOnly]]] call bridge_log; };
            };
        };
    };

    // Arma's soldiers and vehicles near the aircraft, mirrored in DCS (bridge_ms.lua C.unit steers each one)
    bridge_mirror = createHashMap;   // id -> [object, last sent position, direction, time]
    bridge_mirrorN = 0;
    [] spawn {
        private _lastLog = 0;
        while { true } do {
            sleep (1 / (bridge_cfg get "unit_hz"));
            if ((bridge_cfg get "unit_mirror") && { count bridge_jetState > 0 }) then {
                private _c = [bridge_jetState, 0] call bridge_fnc_predict;
                private _all = (_c nearEntities [["Man", "LandVehicle", "StaticWeapon"], bridge_cfg get "unit_radius"]) select {
                    alive _x && { !isObjectHidden _x } && { _x != bridge_shadowJet } && { ([_x] call bridge_fnc_unitSide) != "" }
                };
                // nearest first, measured from the DCS laser spot when there is one (where the pilot is looking)
                private _focus = [_c, getPosASL bridge_dcsLaser] select (!isNull bridge_dcsLaser);
                _all = _all apply { [_x distance2D _focus, _x] };
                _all sort true;
                _all = _all apply { _x select 1 };
                // a big fight: the nearest get a DCS unit each; past that, one per further squad (its
                // leader), so a squad never just vanishes from the pod; all within bridge_unitCap
                private _solo = floor (bridge_unitCap * (bridge_cfg get "unit_solo_share"));
                if (count _all > bridge_unitCap) then {
                    private _pick = _all select [0, _solo];
                    private _groups = createHashMap;
                    { _groups set [group _x, true]; } forEach _pick;
                    {
                        if (count _pick >= bridge_unitCap) exitWith {};
                        private _g = group _x;
                        if !(_g in _groups) then {
                            _groups set [_g, true];
                            private _l = leader _g;
                            _pick pushBack ([_x, _l] select (alive _l && { _l in _all }));
                        };
                    } forEach (_all select [_solo]);
                    _all = _pick;
                };
                private _seen = createHashMap;
                private _sent = 0;
                {
                    private _o = _x;
                    private _id = _o getVariable ["bridge_mid", -1];
                    if (_id < 0) then { bridge_mirrorN = bridge_mirrorN + 1; _id = bridge_mirrorN; _o setVariable ["bridge_mid", _id]; };
                    _seen set [_id, true];
                    private _p = getPosASL _o;
                    private _d = getDir _o;
                    private _last = bridge_mirror getOrDefault [_id, []];
                    if (_last isEqualTo [] || { [_last select 1, _last select 2, _last select 3, _p, _d, time, bridge_cfg get "unit_keepalive"] call bridge_fnc_unitDue }) then {
                        private _lead = _p vectorAdd ((velocity _o) vectorMultiply (bridge_cfg get "unit_lead_s"));
                        [createHashMapFromArray [["t", "unit"], ["id", _id], ["side", [_o] call bridge_fnc_unitSide], ["kind", [_o] call bridge_fnc_unitKind],
                            ["x", _p select 0], ["y", _p select 1], ["lx", _lead select 0], ["ly", _lead select 1], ["hdg", round _d]]] call bridge_fnc_send;
                        bridge_mirror set [_id, [_o, _p, _d, time]];
                        _sent = _sent + 1;
                    };
                } forEach _all;
                // gone: killed, deleted, hidden or out of the area
                private _gone = [];
                { if !(_x in _seen) then { _gone pushBack _x; }; } forEach bridge_mirror;
                {
                    private _o = (bridge_mirror get _x) select 0;
                    [createHashMapFromArray [["t", "unitgone"], ["id", _x], ["dead", !isNull _o && { !alive _o }]]] call bridge_fnc_send;
                    bridge_mirror deleteAt _x;
                } forEach _gone;
                if (time - _lastLog > 30) then {
                    _lastLog = time;
                    ["MIRROR", [["units", count bridge_mirror], ["sent", _sent], ["gone", count _gone]]] call bridge_log;
                };
            };
        };
    };

    // DCS mission restarted (its `up` went back): DCS has none of our units, buildings or weapons now
    bridge_fnc_dcsRestart = {
        ["DCS_RESTART", [["units", count bridge_mirror], ["buildings", count bridge_bldgSent], ["weapons", count bridge_visIds]]] call bridge_log;
        bridge_mirror = createHashMap;            // every unit is sent again at once
        bridge_bldgSent = createHashMap;          // and every building
        { [_x] remoteExecCall ["bridge_fnc_visEnd", 0]; } forEach (keys bridge_visIds);
        bridge_visIds = createHashMap;
        bridge_gunOn = false; publicVariable "bridge_gunOn";
        bridge_turret = [0, 0, -1e9];
        bridge_sight = [0, 0, false, -1e9];
        bridge_dcsOffset = 1e9;
        ["DCS restarted its mission: units and buildings are being sent again"] remoteExecCall ["systemChat", 0];
    };

    // watchdog: link, stuck gun, network numbers, setup check, heartbeat to DCS
    [] spawn {
        private _lost = false;
        private _t0 = time;
        private _setupSaid = false;
        private _lastNet = time;
        private _lastHb = 0;
        while { true } do {
            sleep 1;
            if (time - _lastHb >= 2) then {
                _lastHb = time;
                [createHashMapFromArray [["t", "hb"]]] call bridge_fnc_send;     // DCS says ARMA LINK LOST without these
            };
            if (count bridge_jetState > 0) then {
                private _gap = time - (bridge_jetState select 12);
                if (!_lost && { _gap > (bridge_cfg get "link_lost_s") }) then {
                    _lost = true;
                    ["LINK_LOST", [["gap", _gap toFixed 1]]] call bridge_log;
                    ["DCS link lost (or DCS paused): the aircraft is held where it was last seen"] remoteExecCall ["systemChat", 0];
                    bridge_gunOn = false; publicVariable "bridge_gunOn";
                };
                if (_lost && { _gap < 1 }) then {
                    _lost = false;
                    ["LINK_BACK", []] call bridge_log;
                    ["DCS link back"] remoteExecCall ["systemChat", 0];
                };
            };
            if (bridge_gunOn && { time - bridge_gunSince > (bridge_cfg get "gun_max_s") }) then {
                bridge_gunOn = false; publicVariable "bridge_gunOn";
                ["GUN_TIMEOUT", [["s", (time - bridge_gunSince) toFixed 0]]] call bridge_log;
            };
            if (time - _lastNet >= 30) then {
                _lastNet = time;
                // DLL counters: [received, bad, stale, forwarded, sent, send_errors, fallback_weapons, held, unheard]
                private _st = parseSimpleArray (("bridge" callExtension ["stats", []]) select 0);
                private _was = missionNamespace getVariable ["bridge_dllWas", []];
                if (count _st >= 6 && { count _was >= 6 }) then {
                    if ((_st select 1) > (_was select 1)) then {
                        ["DLL_BAD", [["new", (_st select 1) - (_was select 1)], ["why", "messages from DCS the DLL can't read: DCS scripts and DLL from different versions, or another program sending to the port"]]] call bridge_log;
                    };
                    if ((_st select 5) > (_was select 5)) then {
                        ["DLL_SEND_ERR", [["new", (_st select 5) - (_was select 5)], ["why", "UDP to DCS failed: dcs_host wrong, network or VPN down"]]] call bridge_log;
                    };
                    if (count _st >= 9 && { count _was >= 9 } && { (_st select 8) > (_was select 8) }) then {
                        ["DLL_UNHEARD", [["new", (_st select 8) - (_was select 8)], ["why", "Arma stalled or was loading for over 5 s; DCS messages from then were dropped, not replayed late"]]] call bridge_log;
                    };
                    if ((_st select 0) == (_was select 0) && { count bridge_jetState > 0 }) then {
                        ["DLL_QUIET", [["why", "nothing received in 30 s"]]] call bridge_log;
                    };
                };
                bridge_dllWas = _st;
                bridge_net params ["_maxGap", "_slow", "_n"];
                ["NET", [["updates", _n], ["largest_gap", _maxGap toFixed 2], ["gaps_over_0.25s", _slow]]] call bridge_log;
                if (_n > 0 && { _slow > 10 }) then { ["DCS link is choppy (" + str _slow + " late updates in 30 s): wired network on both ends helps"] remoteExecCall ["systemChat", 0]; };
                bridge_net = [0, 0, 0];
            };
            // a minute in: say exactly which piece is missing, once
            if (!_setupSaid && { time - _t0 > 60 }) then {
                _setupSaid = true;
                private _has = { (bridge_seen getOrDefault [_this, -1]) >= 0 };
                private _msg = switch (true) do {
                    case (!("hello" call _has) && { !("mission" call _has) }): {
                        "Nothing from DCS after 60 s. Check: DCS running a mission; ArmaBridgeExport.lua line in Saved Games\DCS\Scripts\Export.lua; its HOST is this PC's address (VPN address if over the internet); firewall allows UDP 49500 in; tools\bridge_doctor.ps1"
                    };
                    case !("mission" call _has): { "DCS aircraft data arrives, but not the mission script: add bridge_ms.lua as a DO SCRIPT FILE trigger (weapons, map and units won't work without it)" };
                    case !("hello" call _has): { "DCS mission script talks, but no aircraft data: install ArmaBridgeExport.lua (Saved Games\DCS\Scripts, plus the line in Export.lua)" };
                    default { "" };
                };
                if (_msg != "") then {
                    ["SETUP", [["problem", _msg]]] call bridge_log;
                    ["DCS bridge: " + _msg] remoteExecCall ["systemChat", 0];
                };
            };
        };
    };

    // stats to the log every 30 s
    [] spawn {
        while { true } do {
            sleep 30;
            ["STATS", [["dll", ("bridge" callExtension ["stats", []]) select 0], ["unmapped", ("bridge" callExtension ["unmapped", []]) select 0]]] call bridge_log;
        };
    };
};

// ------------------------------------------------------------------ every screen: proxy jet
if (hasInterface) then {
    bridge_proxy = objNull;
    bridge_disp = [];
    bridge_lastFrame = diag_tickTime;
    bridge_rxLocal = 0;
    bridge_rxSeq = -1;
    bridge_clkOff = 1e9;                     // see bridge_fnc_clockFit
    bridge_clkAt = 0;
    bridge_axes = [];                        // drawn [dir, up], smoothed
    addMissionEventHandler ["EachFrame", {
        if (isNil "bridge_jetState" || { count bridge_jetState == 0 }) exitWith {};
        private _st = bridge_jetState;
        if ((_st select 0) != bridge_rxSeq) then {
            bridge_rxSeq = _st select 0;
            bridge_rxLocal = diag_tickTime;
            ([bridge_clkOff, bridge_clkAt, diag_tickTime, _st select 8, diag_tickTime] call bridge_fnc_clockFit) params ["_o", "_late"];
            if (_late > 1) then { _o = diag_tickTime - (_st select 8); };   // DCS clock restarted (new mission): fit again
            bridge_clkOff = _o; bridge_clkAt = diag_tickTime;
        };
        private _dt = diag_tickTime - bridge_lastFrame;
        bridge_lastFrame = diag_tickTime;
        // players see the shadow itself (and ride in it, for a ride-along helicopter)
        if ((bridge_cfg getOrDefault ["shadow_visible", false]) || { call bridge_fnc_rideFor }) exitWith {
            if (!isNull bridge_proxy) then { deleteVehicle bridge_proxy; bridge_proxy = objNull; };
        };
        if (!isNull bridge_proxy && { typeOf bridge_proxy != (0 call bridge_fnc_classFor) }) then { deleteVehicle bridge_proxy; bridge_proxy = objNull; };
        if (isNull bridge_proxy) then {
            bridge_proxy = (0 call bridge_fnc_classFor) createVehicleLocal [_st select 1, _st select 2, 500];
            bridge_proxy allowDamage false;
            bridge_proxy enableSimulation false;    // VERIFY (Test 4): animations with simulation off
            bridge_proxy engineOn true;
        };
        // age from DCS's own time stamp (bridge_fnc_clockFit): arrival jitter no longer moves it
        private _age = ([bridge_clkOff, bridge_clkAt, diag_tickTime, _st select 8, diag_tickTime] call bridge_fnc_clockFit) select 1;
        if (_age > 1) then { _age = (diag_tickTime - bridge_rxLocal) min 1; };   // clock fit not settled yet
        private _pred = [_st, _age] call bridge_fnc_predict;
        if (bridge_disp isEqualTo [] || { (bridge_disp distance _pred) > 500 }) then { bridge_disp = _pred; };
        private _k = 1 - exp (-_dt / (bridge_cfg get "smooth_tc"));
        bridge_disp = bridge_disp vectorAdd ((_pred vectorDiff bridge_disp) vectorMultiply _k);
        ([_st select 4, _st select 5, _st select 6] call bridge_fnc_orient) params ["_tdir", "_tup"];
        if (bridge_axes isEqualTo []) then { bridge_axes = [_tdir, _tup]; };
        private _kr = 1 - exp (-_dt / (bridge_cfg getOrDefault ["smooth_rot_tc", 0.06]));
        bridge_axes = [bridge_axes select 0, bridge_axes select 1, _tdir, _tup, _kr] call bridge_fnc_smoothAxes;
        bridge_axes params ["_dir", "_up"];
        bridge_proxy setPosASL bridge_disp;
        bridge_proxy setVectorDirAndUp [_dir, _up];
        bridge_proxy setVelocity (_st select 7);
        bridge_proxy animateSource ["gear", 1 - (_st select 9), true];   // VERIFY source name for your proxy model
    }];

    // Other DCS player aircraft (server telemetry "air"): a local stand-in each, smoothed like the main
    // one but simpler (heading only, no bank). Class: the airframes table if it lists the type, else a
    // stock jet or helicopter. Gone after air_stale_s without an update.
    bridge_airDrawn = createHashMap;    // uid -> [object, displayed position]
    addMissionEventHandler ["EachFrame", {
        if !(bridge_cfg getOrDefault ["air_draw", true]) exitWith {};
        private _now = time;
        private _seen = [];
        {
            private _e = _x;
            _e params ["_uid", "_cs", "_af", "", "", "", "", "", "_t"];
            if (_now - _t < (bridge_cfg getOrDefault ["air_stale_s", 10])) then {
                _seen pushBack _uid;
                private _d = bridge_airDrawn getOrDefault [_uid, []];
                if (_d isEqualTo [] || { isNull (_d select 0) }) then {
                    private _row = (bridge_cfg getOrDefault ["airframes", createHashMap]) getOrDefault [_af, []];
                    private _c = if (_row isEqualTo []) then { [] } else { ((_row select 0) splitString "|") select { isClass (configFile >> "CfgVehicles" >> _x) } };
                    private _cls = if (_c isEqualTo []) then {
                        bridge_cfg getOrDefault [["air_class_fixed", "air_class_rotary"] select ([_af] call bridge_fnc_isRotary),
                            ["B_Plane_CAS_01_dynamicLoadout_F", "B_Heli_Light_01_F"] select ([_af] call bridge_fnc_isRotary)]
                    } else { _c select 0 };
                    private _p0 = ([_e, _now] call bridge_fnc_airPredict) select 0;
                    private _o = _cls createVehicleLocal [_p0 select 0, _p0 select 1, 500];
                    _o allowDamage false;
                    _o enableSimulation false;
                    _o engineOn true;
                    _d = [_o, _p0];
                    bridge_airDrawn set [_uid, _d];
                };
                ([_e, _now, bridge_cfg getOrDefault ["air_predict_s", 2]] call bridge_fnc_airPredict) params ["_p", "_h"];
                _p set [2, (_p select 2) max ((getTerrainHeightASL _p) + 0.5)];   // DCS sea level vs Arma ground: never under it
                private _disp = _d select 1;
                if ((_disp distance _p) > 300) then { _disp = _p; };
                _disp = _disp vectorAdd ((_p vectorDiff _disp) vectorMultiply (1 - exp (-diag_deltaTime / 0.25)));
                _d set [1, _disp];
                private _o = _d select 0;
                _o setPosASL _disp;
                _o setVectorDirAndUp [[sin _h, cos _h, 0], [0, 0, 1]];
            };
        } forEach (missionNamespace getVariable ["bridge_airPV", []]);
        {
            if !(_x in _seen) then { deleteVehicle ((bridge_airDrawn get _x) select 0); bridge_airDrawn deleteAt _x; };
        } forEach (keys bridge_airDrawn);
    }];

    // IR strobe scroll-wheel actions (the "virtual" strobe; works without the ACE item).
    // They set bridge_strobe on the player, which the server loop above reads.
    bridge_fnc_strobeActions = {
        params ["_u"];
        _u addAction ["<t color='#ff8800'>IR strobe ON (flash)</t>", { (_this select 0) setVariable ["bridge_strobe", "flash", true]; hint "IR strobe ON. Everyone with NVGs sees it. Off when the jet is off target."; },
            nil, 0.4, false, true, "", "(_target getVariable ['bridge_strobe', '']) == ''"];
        _u addAction ["<t color='#ff8800'>IR strobe OFF</t>", { (_this select 0) setVariable ["bridge_strobe", "", true]; hint "IR strobe OFF"; },
            nil, 0.4, false, true, "", "(_target getVariable ['bridge_strobe', '']) != ''"];
    };
    [] spawn {
        waitUntil { sleep 0.5; !isNull player };
        [player] call bridge_fnc_strobeActions;
        player addEventHandler ["Respawn", { [_this select 0] call bridge_fnc_strobeActions; }];
    };
};
