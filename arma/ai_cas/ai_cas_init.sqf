/*
    ai_cas_init.sqf  -  Arma side of the AI CAS pilot (docs/design/ai-cas-pilot.md sections 3.2, 7, 9)

    Setup (server; single player counts as server):
      1. @bridge loaded (bridge_x64.dll with the cas_* commands), BattlEye off.
      2. Copy this ai_cas folder into the mission folder.
      3. init.sqf:   [] execVM "ai_cas\ai_cas_init.sqf";
                   [] execVM "ai_cas\ai_cas_view.sqf";     // pilot's pod view on your screen (Ctrl+T)
      4. Start the voice service:  python voice\service.py   (or --text to type calls)

    Flow: the voice service parses your 9-line and sends cas_task / cas_cmd over UDP 49510.
    The extension hands them to this script as "cas" callbacks. This script flies the
    attack and sends cas_event (in, ten_seconds, spot/no_spot, release, off, impact,
    defending, bingo) back to UDP 49511, where the pilot brain turns them into radio calls.

    Stores: each sortie carries the campaign step's loadout (sheets A10C2-LO-08..10), shown on the jet's pylons
    when it has a dynamic loadout. A kind that runs out gets a "Winchester" call; out of everything, the jet goes
    home to rearm and is back after rearm_min.

    Rules it never breaks: no release without "cleared hot" after its IN call; abort stops
    the run at once; the jet never picks its own targets (combat mode BLUE, targeting off).

    The attack run is scripted (position, heading, speed set every frame) so the final
    attack heading and timeline are exact. Weapon accuracy uses the game-tuned error
    values below, not real-world data.

    Logs [CAS] lines to the RPT for tools/score.py.
    UNTESTED IN GAME (written while the PC was away). First-run checks: ai_cas/README.md.
*/
if (!isServer) exitWith {};
if (isNil "LH_root") then { LH_root = "" };   // "" in a mission folder; "\lh\main\" from the @long_haul mod

if (isNil "aicas_cfg") then {
    aicas_cfg = createHashMapFromArray [
        ["listen", 49510], ["voice_port", 49511],
        // first class found wins; "kw:" = search plane display names/classes for the word
        ["aircraft", ["kw:a-10c", "RHS_A10", "kw:a-10", "B_Plane_CAS_01_dynamicLoadout_F"]],
        ["side", west],
        ["callsign", "Hog 11"],
        ["tos_min", 40],                 // time on station, then bingo / RTB
        ["hold_marker", "aicas_hold"],   // place a marker with this name to set the holding point
        ["hold_dist", 9000],             // otherwise: this far from the JTAC, toward hold_dir
        ["hold_dir", 180],
        ["hold_agl", 3500], ["hold_radius", 3500],
        ["run_agl", 1500],               // release height above the target
        ["min_agl", 300],                // never lower than this over terrain during the run
        ["run_speed", 165],              // m/s on the attack run
        ["spawn_dist", 15000],
        ["lgb",  ["rhs_ammo_gbu12", "Bo_GBU12_LGB"]],
        ["bomb", ["rhs_ammo_mk82", "Bo_Mk82"]],
        ["gun",  ["rhs_ammo_PGU13B_HE", "Gatling_30mm_HE_Plane_CAS_01_F", "B_30mm_HE"]],
        // game-tuned errors (metres, radial): what a hit looks like in this mod, not real data
        ["err_lgb_spot", 3], ["err_lgb_nospot", 60], ["err_bomb", 25], ["err_gun", 12],
        ["spot_radius", 250],            // a laser spot this close to line 6 counts as "spot"
        ["gun_rounds", 40], ["gun_burst_s", 2.5], ["gun_open_m", 1800],
        ["defend_s", 45],
        // stores carried per sortie (loadout sheets A10C2-LO-08..10). Key = the kinds the campaign allows,
        // in this order: gun, lgb, bomb. Values = [gun runs, laser bombs, bombs]. Without the campaign: last row.
        ["steps", createHashMapFromArray [["gun", [8, 0, 0]], ["gun,lgb", [8, 4, 0]], ["gun,lgb,bomb", [8, 4, 6]]]],
        ["stores_default", [8, 4, 6]],
        ["rearm_min", 20],               // Winchester on everything: away this long, then back on station
        // pylons whose magazine name has one of these stay as they are when the loadout is set (AIM-9, pods)
        ["keep_pylon", ["aim9", "aim_9", "sidewinder", "ecm", "alq", "litening", "tgp", "_pod", "pod_"]]
    ];
};

aicas_log = {
    params ["_ev", ["_kv", []]];
    diag_log text format ["[CAS]|%1|%2|%3", time toFixed 2, _ev, (_kv apply { format ["%1=%2", _x select 0, _x select 1] }) joinString ";"];
};

// ------------------------------------------------------------ helpers
// our side: Antistasi's rebels (teamPlayer, independent) when it's running, else aicas_cfg "side"
aicas_fnc_side = { if (isNil "teamPlayer") then { aicas_cfg get "side" } else { teamPlayer } };
aicas_fnc_findClass = {
    params ["_cands", ["_root", "CfgVehicles"], ["_kind", "Plane"]];
    private _found = "";
    {
        if (_found != "") exitWith {};
        if (_x select [0, 3] == "kw:") then {
            private _kw = toLower (_x select [3]);
            {
                if (_found == "" && { getNumber (_x >> "scope") == 2 } && { (configName _x) isKindOf [_kind, configFile >> _root] }
                    && { ((toLower (getText (_x >> "displayName") + " " + configName _x)) find _kw) >= 0 }) then { _found = configName _x };
            } forEach ("true" configClasses (configFile >> _root));
        } else {
            if (isClass (configFile >> _root >> _x)) then { _found = _x };
        };
    } forEach _cands;
    _found
};

aicas_fnc_ammo = {
    params ["_key"];
    private _r = "";
    { if (_r == "" && { isClass (configFile >> "CfgAmmo" >> _x) }) then { _r = _x } } forEach (aicas_cfg get _key);
    _r
};

// a JSON string literal: quotes and backslashes escaped, control characters made spaces
// (a vehicle display name or description with a " in it would otherwise break the whole message)
aicas_fnc_jsonStr = {
    params ["_s"];
    private _o = [34];
    { if (_x == 34 || { _x == 92 }) then { _o pushBack 92; _o pushBack _x } else { _o pushBack ([_x, 32] select (_x < 32)) } } forEach toArray _s;
    _o pushBack 34;
    toString _o
};

aicas_fnc_send = {
    // _kv: [[key, value], ...] for "data"; numbers and strings only
    params ["_ev", ["_kv", []]];
    _kv = _kv + [["sig", parseNumber ((call aicas_fnc_sig) toFixed 2)]];   // radio signal for the voice
    private _data = (_kv apply {
        private _v = _x select 1;
        format ['%1:%2', [_x select 0] call aicas_fnc_jsonStr, if (_v isEqualType "") then { [_v] call aicas_fnc_jsonStr } else { if (_v isEqualType true) then { ["false", "true"] select _v } else { str _v } }]
    }) joinString ",";
    private _json = format ['{"t":"cas_event","ev":"%1","data":{%2}}', _ev, _data];
    private _r = "bridge" callExtension ["cas_send", [_json]];
    if ((_r select 0) != "ok") then { ["SEND_FAIL", [["ev", _ev], ["err", _r select 0]]] call aicas_log };
    ["EVENT", [["ev", _ev]] + _kv] call aicas_log;
};

aicas_fnc_sig = {
    // radio signal 0..1 between the JTAC and the jet: falls off with distance, terrain in between cuts it
    private _j = call aicas_fnc_jtac;
    if (isNull _j || { isNull aicas_plane } || { !alive aicas_plane }) exitWith { 1 };
    private _s = 1 - (((_j distance aicas_plane) / 40000) min 1);
    if (terrainIntersectASL [eyePos _j, getPosASL aicas_plane]) then { _s = _s * 0.45 };
    _s max 0.05
};

aicas_fnc_clock = {
    // the Arma clock as military time "HHMM", _secs of mission time from now (allows for a sped-up day)
    params [["_secs", 0]];
    private _m = round (((dayTime + _secs * timeMultiplier / 3600) mod 24) * 60) mod 1440;
    private _hh = floor (_m / 60); private _mm = _m mod 60;
    format ["%1%2", [str _hh, "0" + str _hh] select (_hh < 10), [str _mm, "0" + str _mm] select (_mm < 10)]
};

aicas_fnc_station = {
    // tells the voice the Arma time and when the jet has to leave, for the check-in
    if (isNull aicas_plane || { !alive aicas_plane }) exitWith {};
    ["station", [["now", [0] call aicas_fnc_clock], ["until", [(aicas_tosEnd - time) max 0] call aicas_fnc_clock]]] call aicas_fnc_send;
};

aicas_fnc_dirCode = {
    params ["_deg"];
    ["N", "NE", "E", "SE", "S", "SW", "W", "NW"] select ((round (_deg / 45)) mod 8)
};

aicas_fnc_where = {
    // how a pilot would say where a shooter is: "the treeline north of the target", "the buildings near Gori"
    params ["_p"];
    private _feat = switch (true) do {
        case (count (nearestTerrainObjects [_p, ["TREE", "SMALL TREE", "BUSH"], 40, false, true]) > 6): { "the treeline" };
        case (count (nearestObjects [_p, ["House", "Building"], 50]) > 1): { "the buildings" };
        case (isOnRoad _p || { (_p nearRoads 30) isNotEqualTo [] }): { "the road" };
        default { "the open ground" };
    };
    private _ref = ""; private _refPos = [];
    if (!isNil "aicas_runTgt" && { aicas_runTgt isNotEqualTo [] } && { aicas_runTgt distance2D _p < 3000 }) then {
        _ref = "the target"; _refPos = aicas_runTgt;
    } else {
        private _j = call aicas_fnc_jtac;
        if (!isNull _j && { _j distance2D _p < 3000 }) then { _ref = "your position"; _refPos = getPosATL _j };
    };
    if (_ref != "") exitWith {
        if ((_refPos distance2D _p) < 150) then { format ["%1 at %2", _feat, _ref] } else {
            private _dw = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"] select ((round ((_refPos getDir _p) / 45)) mod 8);
            format ["%1 %2 of %3", _feat, _dw, _ref]
        };
    };
    private _loc = nearestLocations [_p, ["NameVillage", "NameCity", "NameCityCapital", "NameLocal"], 2500];
    if (_loc isNotEqualTo []) exitWith { format ["%1 near %2", _feat, (text (_loc select 0)) regexReplace ["""", ""]] };
    _feat
};

aicas_fnc_jtac = {
    // the JTAC: first human player on our side, else the first player
    private _p = allPlayers select { side group _x == (call aicas_fnc_side) && alive _x };
    if (_p isEqualTo []) then { _p = allPlayers };
    if (_p isEqualTo []) then { objNull } else { _p select 0 }
};

aicas_fnc_compassToHdg = {
    params ["_c"];
    private _i = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"] find toUpper _c;
    if (_i < 0) then { -1 } else { _i * 45 }
};

aicas_fnc_targetPos = {
    // line 6: TRP n -> marker og_trp_0n; grid digits -> map grid centre. Returns [] if unknown.
    params ["_t"];
    if ((_t getOrDefault ["grid.sensor", ""]) != "") exitWith {
        // line 6 by talk-on: the captured target (or the point under the crosshairs)
        if (!isNull aicas_capture && { alive aicas_capture }) then { getPosATL aicas_capture } else {
            if (aicas_capPos isNotEqualTo []) then { +aicas_capPos } else { [] }
        }
    };
    if ((_t getOrDefault ["grid.jtac", ""]) != "") exitWith {
        private _j = call aicas_fnc_jtac;
        if (isNull _j) then { [] } else { getPosATL _j }
    };
    private _trp = _t getOrDefault ["grid.trp", ""];
    if (_trp != "") exitWith {
        private _n = parseNumber _trp;
        private _m = if (_n > 0) then { format ["og_trp_%1", [str _n, "0" + str _n] select (_n < 10)] } else { "og_trp_" + _trp };
        if (markerType _m != "" || { (getMarkerPos _m) distance2D [0,0] > 1 }) then { getMarkerPos _m } else { [] }
    };
    private _d = _t getOrDefault ["grid.digits", ""];
    if (_d == "") exitWith { [] };
    private _g = [_d] call BIS_fnc_gridToPos;   // [[x, y], [w, h]]: corner and size of the square, in the map's own grid (wiki). Corner + half size = centre
    if (_g isEqualTo [] || { (_g select 0) isEqualTo [] }) exitWith { [] };
    (_g select 0) params ["_x", "_y"];
    (_g select 1) params ["_w", "_h"];
    [_x + _w / 2, _y + _h / 2, 0]
};

aicas_fnc_spotNear = {
    // a laser spot from any player near _pos; returns [object, code] or [objNull, 0]
    params ["_pos"];
    private _best = [objNull, 0];
    private _bd = aicas_cfg get "spot_radius";
    {
        private _lt = laserTarget _x;
        if (!isNull _lt) then {
            private _d = _lt distance2D _pos;
            // ACE sets ace_laser_code only once the code is changed; before that the laser is on ACE_DEFAULT_LASER_CODE (1111)
            if (_d < _bd) then { _bd = _d; _best = [_lt, _x getVariable ["ace_laser_code", (vehicle _x) getVariable ["ace_laser_code",
                missionNamespace getVariable ["ACE_DEFAULT_LASER_CODE", 1688]]]] };
        };
    } forEach (allPlayers + (allUnits select { !isNull laserTarget _x }));
    _best
};

// ------------------------------------------------------------ the jet
aicas_fnc_holdPos = {
    private _m = aicas_cfg get "hold_marker";
    if (getMarkerType _m != "" || { (getMarkerPos _m) distance2D [0,0] > 1 }) exitWith { getMarkerPos _m };
    private _j = call aicas_fnc_jtac;
    private _c = if (isNull _j) then { [worldSize / 2, worldSize / 2, 0] } else { getPosATL _j };
    _c getPos [aicas_cfg get "hold_dist", aicas_cfg get "hold_dir"]
};

aicas_fnc_hold = {
    if (isNull aicas_plane) exitWith {};
    private _g = group aicas_plane;
    { deleteWaypoint _x } forEachReversed waypoints _g;
    private _hp = call aicas_fnc_holdPos;
    private _wp = _g addWaypoint [_hp, 0];
    _wp setWaypointType "LOITER";
    _wp setWaypointLoiterType "CIRCLE_L";
    _wp setWaypointLoiterRadius (aicas_cfg get "hold_radius");
    _wp setWaypointSpeed "NORMAL";
    aicas_plane flyInHeight (aicas_cfg get "hold_agl");
    aicas_state = "HOLDING";
    ["HOLD", [["x", (_hp select 0) toFixed 0], ["y", (_hp select 1) toFixed 0]]] call aicas_log;
};

// ------------------------------------------------------------ stores (loadout, pylons, Winchester)
aicas_fnc_loadout = {
    // [gun runs, laser bombs, bombs] for this sortie, from the campaign step (aicas_allowed) or the default
    private _row = aicas_cfg get "stores_default";
    if (!isNil "aicas_allowed") then {
        private _k = (["gun", "lgb", "bomb"] select { _x in aicas_allowed }) joinString ",";
        _row = (aicas_cfg get "steps") getOrDefault [_k, [0, 0, 0]];
    };
    createHashMapFromArray [["gun", _row select 0], ["lgb", _row select 1], ["bomb", _row select 2]]
};

aicas_fnc_keepPylon = {
    params ["_mag"];
    private _m = toLower _mag;
    _m != "" && { ((aicas_cfg get "keep_pylon") findIf { (_m find _x) >= 0 }) >= 0 }
};

aicas_fnc_pylons = {
    // puts the sortie's bombs on the jet's pylons (dynamic-loadout aircraft only) so they show in game.
    // Returns [[pylon, kind, count], ...]; [] if the aircraft has no pylons or no matching magazines.
    params ["_pl", "_n"];
    private _info = getAllPylonsInfo _pl;
    if (_info isEqualTo []) exitWith { [] };
    { _x params ["_i", "", "", "_mag"]; if !([_mag] call aicas_fnc_keepPylon) then { _pl setPylonLoadout [_i, "", true] } } forEach _info;
    private _map = [];
    {
        private _kind = _x;
        private _left = _n getOrDefault [_kind, 0];
        private _ammo = toLower (_kind call aicas_fnc_ammo);
        if (_left > 0 && { _ammo != "" }) then {
            {
                _x params ["_i", "", "", "_mag"];
                if (_left > 0 && { _mag == "" } && { (_map findIf { (_x select 0) == _i }) < 0 }) then {
                    private _cands = (_pl getCompatiblePylonMagazines _i) select { toLower getText (configFile >> "CfgMagazines" >> _x >> "ammo") == _ammo };
                    if (_cands isNotEqualTo []) then {
                        // the biggest rack that doesn't carry more than is left
                        private _best = ""; private _bc = 0;
                        {
                            private _c = getNumber (configFile >> "CfgMagazines" >> _x >> "count");
                            if (_c <= _left && { _c > _bc }) then { _best = _x; _bc = _c };
                        } forEach _cands;
                        if (_best != "") then {
                            _pl setPylonLoadout [_i, _best, true];
                            _pl setAmmoOnPylon [_i, _bc];
                            _map pushBack [_i, _kind, _bc];
                            _left = _left - _bc;
                        };
                    };
                };
            } forEach (getAllPylonsInfo _pl);
        };
    } forEach ["lgb", "bomb"];
    _map
};

aicas_fnc_left = {
    // kinds still on the jet that the campaign allows
    ["lgb", "bomb", "gun"] select { (aicas_stores getOrDefault [_x, 0]) > 0 && { isNil "aicas_allowed" || { _x in aicas_allowed } } }
};

aicas_fnc_expend = {
    // one store (or one gun run) used: count it, take it off its pylon, call Winchester when a kind runs out
    params ["_kind"];
    private _n = (aicas_stores getOrDefault [_kind, 0]) - 1;
    aicas_stores set [_kind, _n max 0];
    private _k = aicas_pylonMap findIf { (_x select 1) == _kind && { (_x select 2) > 0 } };
    if (_k >= 0) then {
        (aicas_pylonMap select _k) params ["_i", "", "_c"];
        if (!isNull aicas_plane) then { aicas_plane setAmmoOnPylon [_i, _c - 1] };
        (aicas_pylonMap select _k) set [2, _c - 1];
    };
    ["STORES", [["gun", aicas_stores get "gun"], ["lgb", aicas_stores get "lgb"], ["bomb", aicas_stores get "bomb"]]] call aicas_log;
    if (_n <= 0) then {
        private _left = call aicas_fnc_left;
        ["winchester", [["kind", _kind], ["left", _left joinString ","], ["all", _left isEqualTo []], ["back_min", aicas_cfg get "rearm_min"]]] call aicas_fnc_send;
        ["WINCHESTER", [["kind", _kind], ["left", _left joinString ","]]] call aicas_log;
        if (_left isEqualTo []) then { [] spawn { sleep 8; call aicas_fnc_rearm } };
    };
};

aicas_fnc_rearm = {
    // Winchester on everything: home to rearm, back on station after rearm_min with a fresh loadout
    if (isNull aicas_plane || { aicas_state in ["RTB", "REARM"] }) exitWith {};
    call aicas_fnc_rtb;
    aicas_state = "REARM";
    ["REARM", [["min", aicas_cfg get "rearm_min"]]] call aicas_log;
    [] spawn {
        sleep (60 * (aicas_cfg get "rearm_min"));
        waitUntil { sleep 2; isNull aicas_plane };          // the old jet is gone (aicas_fnc_rtb deletes it)
        aicas_state = "OFF";
        private _pl = call aicas_fnc_spawn;
        if (!isNull _pl) then {
            ["rearmed", [["left", (call aicas_fnc_left) joinString ","], ["until", [60 * (aicas_cfg get "tos_min")] call aicas_fnc_clock]]] call aicas_fnc_send;
        };
    };
};

aicas_fnc_spawn = {
    if (!isNull aicas_plane && { alive aicas_plane }) exitWith { aicas_plane };
    private _cls = [aicas_cfg get "aircraft"] call aicas_fnc_findClass;
    if (_cls == "") exitWith { ["NO_AIRCRAFT", []] call aicas_log; objNull };
    private _hp = call aicas_fnc_holdPos;
    private _sp = _hp getPos [aicas_cfg get "spawn_dist", random 360];
    _sp set [2, aicas_cfg get "hold_agl"];
    private _pl = createVehicle [_cls, _sp, [], 0, "FLY"];
    (call aicas_fnc_side) createVehicleCrew _pl;
    if (isNull driver _pl) then { createVehicleCrew _pl };
    private _g = group driver _pl;
    _g setGroupIdGlobal [aicas_cfg get "callsign"];
    _g setCombatMode "BLUE";
    _g setBehaviour "CARELESS";
    { _x disableAI "TARGET"; _x disableAI "AUTOTARGET"; _x disableAI "AUTOCOMBAT"; _x allowFleeing 0 } forEach crew _pl;
    _pl setVelocityModelSpace [0, 150, 0];
    _pl addEventHandler ["IncomingMissile", { _this spawn aicas_fnc_defend }];
    _pl addEventHandler ["Hit", {
        params ["_pl", "_src"];
        if (!alive _pl || { time < (_pl getVariable ["aicas_hitT", -99]) + 8 }) exitWith {};
        _pl setVariable ["aicas_hitT", time];
        private _e1 = _pl getHitPointDamage "HitEngine"; if (isNil "_e1") then { _e1 = 0 };
        private _e2 = _pl getHitPointDamage "HitEngine2"; if (isNil "_e2") then { _e2 = 0 };
        private _eng = switch (true) do { case (_e1 > 0.4): { "left" }; case (_e2 > 0.4): { "right" }; default { "" } };
        ["HIT", [["dmg", (damage _pl) toFixed 2], ["engine", _eng], ["by", typeOf _src]]] call aicas_log;
        ["hit", [["dmg", parseNumber ((damage _pl) toFixed 2)], ["engine", _eng]]] call aicas_fnc_send;
    }];
    [_pl] spawn aicas_fnc_watch;
    _pl addEventHandler ["Killed", {
        ["LOST", [["by", typeOf (_this select 1)]]] call aicas_log;
        ["defending", [["lost", true]]] call aicas_fnc_send;
        aicas_state = "LOST";
    }];
    aicas_plane = _pl;
    publicVariable "aicas_plane";
    aicas_stores = call aicas_fnc_loadout;
    aicas_pylonMap = [_pl, aicas_stores] call aicas_fnc_pylons;
    ["LOADOUT", [["gun", aicas_stores get "gun"], ["lgb", aicas_stores get "lgb"], ["bomb", aicas_stores get "bomb"],
                 ["pylons", (aicas_pylonMap apply { format ["%1:%2x%3", _x select 0, _x select 2, _x select 1] }) joinString " "]]] call aicas_log;
    private _j = call aicas_fnc_jtac;
    if (!isNull _j) then { [getPosATL _j] call aicas_fnc_sensorSet };   // pod starts on the JTAC
    aicas_tosEnd = time + 60 * (aicas_cfg get "tos_min");
    ["SPAWN", [["class", _cls], ["ammo_lgb", "lgb" call aicas_fnc_ammo], ["ammo_bomb", "bomb" call aicas_fnc_ammo], ["ammo_gun", "gun" call aicas_fnc_ammo]]] call aicas_log;
    call aicas_fnc_hold;
    call aicas_fnc_station;
    _pl
};

aicas_fnc_watch = {
    // tells the voice when the jet is being shot at (and from where) and when the JTAC's smoke is near the target
    params ["_pl"];
    while { alive _pl } do {
        sleep 1.5;
        private _pos = getPosATL _pl;
        private _shooter = objNull;
        {
            private _par = getShotParents _x;
            private _who = _par select 1;
            if (isNull _who) then { _who = _par select 0 };
            if (!isNull _who && { _who != _pl } && { [side group _who, call aicas_fnc_side] call BIS_fnc_sideIsEnemy }) exitWith { _shooter = _who };
        } forEach ((_pos nearObjects ["BulletCore", 150]) + (_pos nearObjects ["ShellCore", 250]));
        if (!isNull _shooter) then {
            ["taking_fire", [["where", [getPosATL _shooter] call aicas_fnc_where]]] call aicas_fnc_send;
        };
        if (aicas_state in ["INBOUND", "RUN"] && { !(_pl getVariable ["aicas_smoke", false]) } && { !isNil "aicas_runTgt" } && { aicas_runTgt isNotEqualTo [] }) then {
            private _sm = nearestObjects [aicas_runTgt, ["SmokeShell"], 500];
            if (_sm isNotEqualTo []) then {
                _pl setVariable ["aicas_smoke", true];
                private _c = toLower typeOf (_sm select 0);
                private _col = "";
                { if ((_c find _x) >= 0) exitWith { _col = _x } } forEach ["red", "green", "blue", "yellow", "purple", "orange", "white"];
                ["smoke", [["color", _col]]] call aicas_fnc_send;
            };
        };
    };
};

aicas_fnc_defend = {
    params ["_pl", "_ammo", "_shooter"];
    if (aicas_state in ["DEFENDING", "LOST", "RTB"]) exitWith {};
    private _wasRun = aicas_state in ["RUN", "INBOUND"];
    aicas_abortRun = true;
    aicas_state = "DEFENDING";
    ["DEFEND", [["missile", _ammo], ["shooter", typeOf _shooter], ["in_run", _wasRun]]] call aicas_log;
    private _cm = (weapons _pl) select { "cmflare" in toLower _x || { "flare" in toLower _x } };
    if (_cm isNotEqualTo []) then {
        for "_i" from 1 to 6 do { [_pl, _cm select 0] call BIS_fnc_fire; sleep 0.35 };
    };
    // break away from the shooter, then back to holding
    private _away = (_shooter getDir _pl);
    (group _pl) move ((getPosATL _pl) getPos [6000, _away]);
    ["defending", [["from", typeOf _shooter], ["bear", [_pl getDir _shooter] call aicas_fnc_dirCode], ["agl", round ((getPosATL _pl) select 2)]]] call aicas_fnc_send;
    sleep 15;   // about as long as a missile lasts: then he says whether he's clean
    if (alive _pl) then { ["defend_over", [["damaged", (damage _pl) > 0.1]]] call aicas_fnc_send };
    sleep (((aicas_cfg get "defend_s") - 15) max 0);
    if (alive _pl && { aicas_state == "DEFENDING" }) then { call aicas_fnc_hold };
};

// ------------------------------------------------------------ weapons
aicas_fnc_guide = {
    // keeps a falling store on track for _aim (game accuracy model), reports impact
    params ["_shell", "_aim", "_truePos", "_kind"];
    private _last = getPosASL _shell;
    private _t0 = time;
    while { !isNull _shell && { alive _shell } && { time - _t0 < 60 } } do {
        _last = getPosASL _shell;
        private _v = velocity _shell;
        private _toAim = (_aim vectorDiff _last);
        private _h = sqrt ((_toAim select 0) ^ 2 + (_toAim select 1) ^ 2);
        private _sp2 = sqrt ((_v select 0) ^ 2 + (_v select 1) ^ 2) max 1;
        // time to fall the remaining height at the current sink rate (at least 0.5 s)
        private _tf = ((((_last select 2) - (_aim select 2)) / ((-(_v select 2)) max 20))) max 0.5;
        private _need = (_h / _tf) min (_sp2 * 1.3);
        private _dir = _toAim vectorMultiply (1 / (_h max 0.01));
        _shell setVelocity [(_dir select 0) * _need, (_dir select 1) * _need, _v select 2];
        sleep 0.1;
    };
    private _j = call aicas_fnc_jtac;
    private _friend = if (isNull _j) then { -1 } else { round ((ASLToAGL _last) distance2D _j) };
    private _kv = [["miss_m", round (_last distance2D _truePos)], ["friendly_m", _friend], ["kind", _kind]];
    ["impact", _kv] call aicas_fnc_send;
    ["IMPACT", _kv + [["x", (_last select 0) toFixed 0], ["y", (_last select 1) toFixed 0]]] call aicas_log;
};

aicas_fnc_release = {
    params ["_kind", "_aimASL", "_truePos"];
    private _pl = aicas_plane;
    private _ammo = _kind call aicas_fnc_ammo;
    if (_ammo == "") exitWith { ["NO_AMMO", [["kind", _kind]]] call aicas_log };
    if (_kind == "gun") exitWith {
        private _n = aicas_cfg get "gun_rounds";
        private _dt = (aicas_cfg get "gun_burst_s") / _n;
        private _err = aicas_cfg get "err_gun";
        for "_i" from 1 to _n do {
            private _from = (getPosASL _pl) vectorAdd ((vectorDir _pl) vectorMultiply 15);
            private _tgt = _aimASL vectorAdd [(random 2 - 1) * _err, (random 2 - 1) * _err, 0];
            private _dir = vectorNormalized (_tgt vectorDiff _from);
            private _o = createVehicle [_ammo, ASLToAGL _from, [], 0, "CAN_COLLIDE"];
            _o setPosASL _from;
            _o setVectorDir _dir;
            _o setVelocity (_dir vectorMultiply 1000);
            sleep _dt;
        };
        private _j = call aicas_fnc_jtac;
        private _kv = [["miss_m", round ((ASLToAGL _aimASL) distance2D _truePos)], ["friendly_m", if (isNull _j) then { -1 } else { round (_j distance2D _truePos) }], ["kind", "gun"]];
        ["impact", _kv] call aicas_fnc_send;
        ["IMPACT", _kv] call aicas_log;
    };
    private _from = (getPosASL _pl) vectorAdd [0, 0, -4];
    private _o = createVehicle [_ammo, ASLToAGL _from, [], 0, "CAN_COLLIDE"];
    _o setPosASL _from;
    _o setVectorDirAndUp [vectorDir _pl, vectorUp _pl];
    _o setVelocity (velocity _pl);
    _o setShotParents [_pl, driver _pl];
    [_o, _aimASL, _truePos, _kind] spawn aicas_fnc_guide;
};

// ------------------------------------------------------------ the attack run
aicas_fnc_run = {
    params ["_t"];
    if (isNull aicas_plane || { !alive aicas_plane }) then { call aicas_fnc_spawn };
    private _pl = aicas_plane;
    if (isNull _pl) exitWith {};
    private _tgt = [_t] call aicas_fnc_targetPos;
    if (_tgt isEqualTo []) exitWith {
        ["NO_TARGET", [["grid", _t getOrDefault ["grid.digits", _t getOrDefault ["grid.trp", "?"]]]]] call aicas_log;
        ["no_spot", [["reason", "no target position"]]] call aicas_fnc_send;
    };
    _tgt set [2, getTerrainHeightASL _tgt];
    aicas_runTgt = +_tgt;
    _pl setVariable ["aicas_smoke", false];
    if (isNull aicas_capture) then { [_tgt] call aicas_fnc_sensorSet };   // pod on line 6
    private _hdg = _t getOrDefault ["hdg", 0];
    private _distM = (_t getOrDefault ["dist_nm", 5]) * 1852;
    private _mark = _t getOrDefault ["mark.type", ""];
    private _code = _t getOrDefault ["mark.code", 0];
    private _kind = toLower (_t getOrDefault ["ord", ["bomb", "lgb"] select (_mark == "laser")]);
    if !(_kind in ["lgb", "bomb", "gun"]) then { _kind = "bomb" };
    // campaign gating (camp_init.sqf sets aicas_allowed from mainline operations)
    if (!isNil "aicas_allowed") then {
        if (aicas_allowed isEqualTo []) exitWith { _kind = "" };
        if !(_kind in aicas_allowed) then { _kind = aicas_allowed select 0 };
    };
    if (_kind == "") exitWith {
        ["unable", [["why", "no CAS weapons unlocked yet"]]] call aicas_fnc_send;
        aicas_state = "HOLDING";
    };
    // stores: a kind that's run out is swapped for one that's left, and the pilot says so
    if (isNil "aicas_stores") then { aicas_stores = call aicas_fnc_loadout; aicas_pylonMap = [] };
    if ((aicas_stores getOrDefault [_kind, 0]) <= 0) then {
        private _left = call aicas_fnc_left;
        private _sub = if (_left isEqualTo []) then { "" } else { _left select 0 };
        ["winchester", [["kind", _kind], ["left", _left joinString ","], ["all", _left isEqualTo []], ["sub", _sub], ["back_min", aicas_cfg get "rearm_min"]]] call aicas_fnc_send;
        _kind = _sub;
    };
    if (_kind == "") exitWith { aicas_state = "HOLDING"; [] spawn { sleep 6; call aicas_fnc_rearm } };
    private _egHdg = [_t getOrDefault ["egress", ""]] call aicas_fnc_compassToHdg;
    if (_egHdg < 0) then { _egHdg = _hdg + 90 };

    // IP: the 9-line says heading and distance from the IP to the target
    private _ip = _tgt getPos [_distM, _hdg + 180];
    private _ipm = "ip_" + (_t getOrDefault ["ip.name", ""]);
    if (getMarkerType _ipm != "") then {
        private _mp = getMarkerPos _ipm;
        ["IP_MARKER", [["name", _ipm], ["diff_m", round (_mp distance2D _ip)]]] call aicas_log;
    };
    private _relAgl = if (_kind == "gun") then { 600 } else { aicas_cfg get "run_agl" };
    private _alt = (_tgt select 2) + _relAgl;
    private _v = aicas_cfg get "run_speed";
    // release distance before the target: level release, fall time from height
    private _fall = sqrt (2 * _relAgl / 9.81);
    private _relDist = if (_kind == "gun") then { aicas_cfg get "gun_open_m" } else { _v * _fall };

    aicas_state = "INBOUND"; aicas_cleared = false; aicas_dry = false; aicas_abortRun = false;
    ["PUSH", [["hdg", _hdg], ["kind", _kind], ["mark", _mark], ["code", _code], ["tx", (_tgt select 0) toFixed 0], ["ty", (_tgt select 1) toFixed 0]]] call aicas_log;

    // 1. AI flies to a point 4 km behind the IP, then the script takes over
    private _g = group _pl;
    { deleteWaypoint _x } forEachReversed waypoints _g;
    private _pre = _ip getPos [4000, _hdg + 180];
    _g move _pre;
    _pl flyInHeight (_relAgl max 600);
    private _tOut = time + 300;
    waitUntil { sleep 0.5; aicas_abortRun || { !alive _pl } || { _pl distance2D _pre < 2500 } || { time > _tOut } };
    if (aicas_abortRun || { !alive _pl }) exitWith { if (alive _pl && aicas_state != "DEFENDING") then { call aicas_fnc_hold } };

    // 2. scripted run: straight line on the attack heading from the IP to the release point
    private _dir = [sin _hdg, cos _hdg, 0];
    private _startPos = +_ip; _startPos set [2, _alt max ((getTerrainHeightASL _ip) + (aicas_cfg get "min_agl"))];
    private _total = (_distM - _relDist) max 500;
    private _t0 = time;
    private _sent10 = false; private _sentSpot = false; private _released = false;
    aicas_state = "RUN";
    ["in", [["hdg", _hdg]]] call aicas_fnc_send;
    private _aim = +_tgt;
    while { alive _pl && { !aicas_abortRun } } do {
        private _s = (time - _t0) * _v;
        private _p = _ip vectorAdd (_dir vectorMultiply _s);
        private _z = ((_startPos select 2) + ((_alt - (_startPos select 2)) * ((_s / _total) min 1))) max ((getTerrainHeightASL _p) + (aicas_cfg get "min_agl"));
        _p set [2, _z];
        _pl setPosASL _p;
        _pl setVectorDirAndUp [_dir, [0, 0, 1]];
        _pl setVelocity (_dir vectorMultiply _v);
        private _left = (_total - _s) / _v;
        if (!_sent10 && { _left <= 10 }) then {
            _sent10 = true;
            ["ten_seconds", []] call aicas_fnc_send;
        };
        if (!_sentSpot && { _left <= 8 } && { _mark == "laser" }) then {
            _sentSpot = true;
            ([_tgt] call aicas_fnc_spotNear) params ["_lt", "_c"];
            if (!isNull _lt && { _code == 0 || { _c == _code } }) then {
                _aim = getPosASL _lt;
                ["spot", [["code", _c]]] call aicas_fnc_send;
            } else {
                _aim = [];
                ["no_spot", [["have_code", _c], ["want_code", _code]]] call aicas_fnc_send;
            };
        };
        if (_s >= _total) exitWith {
            if (aicas_cleared && { !aicas_dry }) then {
                private _err = switch (true) do {
                    case (_kind == "lgb" && { _aim isNotEqualTo [] }): { aicas_cfg get "err_lgb_spot" };
                    case (_kind == "lgb"): { aicas_cfg get "err_lgb_nospot" };
                    case (_kind == "gun"): { 0 };
                    default { aicas_cfg get "err_bomb" };
                };
                private _base = if (_aim isEqualTo []) then { _tgt } else { _aim };
                private _a = random 360; private _r = _err * sqrt (random 1);
                private _aimPt = _base vectorAdd [_r * sin _a, _r * cos _a, 0];
                _aimPt set [2, getTerrainHeightASL _aimPt];
                ["release", [["kind", _kind]]] call aicas_fnc_send;
                if (_kind == "gun") then { [] spawn { sleep 3; ["low_alt", []] call aicas_fnc_send } };   // pull-off: Betty's altitude call
                ["RELEASE", [["kind", _kind], ["err_m", _err], ["spot", _aim isNotEqualTo []]]] call aicas_log;
                [_kind, _aimPt, _tgt] spawn aicas_fnc_release;
                _released = true;
                [_kind] call aicas_fnc_expend;
            } else {
                ["DRY", [["cleared", aicas_cleared], ["dry", aicas_dry]]] call aicas_log;
            };
        };
        sleep 0.02;
    };
    if (!alive _pl) exitWith {};
    if (aicas_abortRun) exitWith {
        ["ABORTED", [["released", _released]]] call aicas_log;
        if (aicas_state != "DEFENDING") then { call aicas_fnc_hold };
    };

    // 3. egress, "off", then back to holding
    aicas_state = "EGRESS";
    _g move ((getPosATL _pl) getPos [7000, _egHdg]);
    sleep 6;
    ["off", [["released", _released]]] call aicas_fnc_send;
    sleep 30;
    if (alive _pl && { aicas_state == "EGRESS" }) then { call aicas_fnc_hold };
};

aicas_fnc_rtb = {
    if (isNull aicas_plane) exitWith {};
    aicas_abortRun = true;
    aicas_state = "RTB";
    private _pl = aicas_plane;
    (group _pl) move ((getPosATL _pl) getPos [30000, (call aicas_fnc_holdPos) getDir _pl]);
    ["RTB", []] call aicas_log;
    [_pl] spawn { params ["_pl"]; sleep 120; { deleteVehicle _x } forEach crew _pl; deleteVehicle _pl; aicas_plane = objNull };
};

// ------------------------------------------------------------ messages from the voice service
aicas_fnc_onMessage = {
    params ["_fn", "_data"];
    private _h = createHashMapFromArray (parseSimpleArray _data);
    switch (_fn) do {
        case "cas_task": {
            if (aicas_state in ["RUN", "INBOUND"]) exitWith { ["BUSY", [["state", aicas_state]]] call aicas_log };
            aicas_task = _h;
            [_h] spawn aicas_fnc_run;
        };
        case "cas_cmd": {
            private _c = _h getOrDefault ["cmd", ""];
            ["CMD", [["cmd", _c], ["state", aicas_state]]] call aicas_log;
            switch (_c) do {
                case "cleared_hot": { if (aicas_state == "RUN") then { aicas_cleared = true } else { ["CLEARED_IGNORED", [["state", aicas_state]]] call aicas_log } };
                case "abort": { aicas_abortRun = true };
                case "continue_dry": { aicas_dry = true };
                case "hold": { aicas_abortRun = true; [] spawn { sleep 0.2; call aicas_fnc_hold } };
                case "push": { if (!isNil "aicas_task") then { [aicas_task] spawn aicas_fnc_run } };
                case "rtb": { call aicas_fnc_rtb };
                case "check_in": { if (aicas_state == "REARM") exitWith { ["unable", [["why", "still rearming"]]] call aicas_fnc_send }; [] spawn { private _new = isNull aicas_plane || { !alive aicas_plane }; call aicas_fnc_spawn; if (!_new) then { call aicas_fnc_station } } };
                case "sensor": { [_h] spawn aicas_fnc_sensorCmd };
            };
        };
        case "isr_task": { if (!isNil "isr_fnc_onTask") then { [_h] spawn isr_fnc_onTask } };
    };
};

// ------------------------------------------------------------ start
call compile preprocessFileLineNumbers (LH_root + "ai_cas\ai_cas_sensor.sqf");
aicas_plane = objNull; aicas_state = "OFF"; aicas_cleared = false; aicas_dry = false; aicas_abortRun = false;
private _ver = "bridge" callExtension "version";
if (_ver == "") exitWith {
    ["NO_EXTENSION", []] call aicas_log;
    systemChat "AI CAS: bridge extension not loaded (enable @bridge, BattlEye off).";
};
private _r = "bridge" callExtension ["cas_start", [aicas_cfg get "listen", aicas_cfg get "voice_port"]];
["INIT", [["ext", _ver], ["start", _r select 0], ["aircraft", [aicas_cfg get "aircraft"] call aicas_fnc_findClass]]] call aicas_log;
systemChat format ["AI CAS: %1", _r select 0];

addMissionEventHandler ["ExtensionCallback", {
    params ["_name", "_fn", "_data"];
    if (_name == "cas") then { [_fn, _data] call aicas_fnc_onMessage };
}];

// time on station
[] spawn {
    while { true } do {
        sleep 10;
        if (!isNull aicas_plane && { alive aicas_plane } && { !(aicas_state in ["RTB", "RUN", "REARM"]) } && { time > aicas_tosEnd }) then {
            ["bingo", []] call aicas_fnc_send;
            call aicas_fnc_rtb;
        };
    };
};

[] spawn { sleep 2; call aicas_fnc_spawn };
