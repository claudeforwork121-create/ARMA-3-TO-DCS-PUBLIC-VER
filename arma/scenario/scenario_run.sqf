/*
    scenario_run.sqf  -  self-running training scenario (server side)

    Setup (once): copy the "scenario" folder into your mission folder, and put this
    in initServer.sqf:

        SCN_data = call compile preprocessFileLineNumbers "scenario\scenario_data.sqf";
        [SCN_data] execVM "scenario\scenario_run.sqf";

    Then for each event: run tools/scenario_gen.py, copy the generated
    scenario_data.sqf over scenario\scenario_data.sqf, and start the mission.

    Requirements: CBA_A3 (comes with ACE3). Host the mission yourself
    (Singleplayer, or Multiplayer > Host); a dedicated server needs the
    remoteExec targets checked.

    Every event is written to the RPT log as
        [SCN]|<seconds since start>|<EVENT>|key=value;key=value
    tools/score.py reads those lines together with the bridge log.

    Untested in game: written while the PC was away. Treat the first run as a test.
*/
params [["_scn", createHashMap, [createHashMap]]];
if (!isServer) exitWith {};
if (count _scn == 0) exitWith { diag_log "[SCN] no scenario data"; };

SCN_S = _scn;
SCN_C = call compile preprocessFileLineNumbers "scenario\scenario_classes.sqf";
SCN_t0 = time;
SCN_units = [];
SCN_groups = createHashMap;
SCN_over = false;

// ------------------------------------------------------------------ helpers

SCN_fnc_log = {
    params ["_ev", ["_kv", []]];
    private _parts = _kv apply { format ["%1=%2", _x select 0, _x select 1] };
    diag_log text format ["[SCN]|%1|%2|%3", (time - SCN_t0) toFixed 1, _ev, _parts joinString ";"];
};

SCN_fnc_cls = {
    params ["_role"];
    selectRandom (SCN_C getOrDefault [_role, SCN_C get "rifleman"])
};

SCN_fnc_ring = {
    params ["_c", "_r0", "_r1"];
    private _a = random 360;
    private _r = _r0 + random (_r1 - _r0);
    [(_c select 0) + _r * sin _a, (_c select 1) + _r * cos _a, 0]
};

SCN_fnc_safe = {
    params ["_c", "_r"];
    private _c2 = [_c select 0, _c select 1];
    private _p = [_c2, 0, _r, 6, 0, 0.35, 0, [], [_c2, _c2]] call BIS_fnc_findSafePos;
    [_p select 0, _p select 1, 0]
};

SCN_fnc_posKV = {
    params ["_p"];
    [["x", (_p select 0) toFixed 1], ["y", (_p select 1) toFixed 1], ["grid", mapGridPosition _p], ["elev", (getTerrainHeightASL _p) toFixed 1]]
};

SCN_fnc_track = {
    params ["_obj", "_id", "_cat"];
    _obj setVariable ["scn_id", _id];
    _obj setVariable ["scn_cat", _cat];
    _obj addEventHandler ["Killed", {
        params ["_u", "_killer", "_inst"];
        private _src = if (isNull _inst) then { _killer } else { _inst };
        private _p = getPosASL _u;
        ["KILLED", [
            ["id", _u getVariable ["scn_id", "?"]],
            ["cat", _u getVariable ["scn_cat", "?"]],
            ["class", typeOf _u],
            ["x", (_p select 0) toFixed 1], ["y", (_p select 1) toFixed 1],
            ["by", typeOf _killer],     // the vehicle (a bridge weapon's parent is the jet)
            ["inst", typeOf _src],      // who pulled the trigger (the jet's pilot for bridge weapons)
            ["by_player", isPlayer _src]
        ]] call SCN_fnc_log;
    }];
    if (_obj isKindOf "CAManBase") then { _obj setSkill (SCN_S get "ai_skill"); };
    SCN_units pushBack _obj;
};

SCN_fnc_crew = {
    // crew a vehicle and move the crew into _grp
    params ["_v", "_grp", "_id"];
    createVehicleCrew _v;
    (crew _v) joinSilent _grp;
    { [_x, _id, "target_crew"] call SCN_fnc_track } forEach crew _v;
};

SCN_fnc_spawnCiv = {
    params ["_p", ["_wander", false]];
    private _g = createGroup [civilian, true];
    private _u = _g createUnit [selectRandom (SCN_C get "civilian"), _p, [], 0, "CAN_COLLIDE"];
    _u setPosATL _p;
    if (_wander) then { [_g, _p, 150] call CBA_fnc_taskPatrol; } else { _u disableAI "PATH"; };
    [_u, "CIV", "civilian"] call SCN_fnc_track;
    _u
};

SCN_fnc_findBuilding = {
    params ["_c", "_minPos"];
    private _r = 400;
    private _b = objNull;
    while { isNull _b && _r <= 1600 } do {
        private _cand = (nearestObjects [_c, ["House", "Building"], _r]) select { count (_x buildingPos -1) >= _minPos && damage _x < 0.5 };
        if (count _cand > 0) then { _b = selectRandom _cand; };
        _r = _r * 2;
    };
    _b
};

SCN_fnc_noLosPos = {
    // a position _r0.._r1 m from the JTAC that he can't see (terrain blocks it)
    params ["_r0", "_r1"];
    private _eye = eyePos SCN_jtac;
    private _best = [getPos SCN_jtac, _r0, _r1] call SCN_fnc_ring;
    for "_i" from 1 to 16 do {
        private _cand = [getPos SCN_jtac, _r0, _r1] call SCN_fnc_ring;
        _cand = [_cand, 50] call SCN_fnc_safe;
        if (terrainIntersectASL [_eye, (AGLToASL _cand) vectorAdd [0, 0, 1.7]]) exitWith { _best = _cand; };
    };
    _best
};

// ------------------------------------------------------------------ spawners

SCN_fnc_spawnVehicles = {
    params ["_T"];
    private _c = [_T get "x", _T get "y", 0];
    private _centre = [_c, 400] call SCN_fnc_safe;
    if ((_T get "terrain") == "forest") then {
        private _best = selectBestPlaces [_c, 400, "forest + trees - houses - (2 * sea)", 40, 1];
        if (count _best > 0) then { private _bp = (_best select 0) select 0; _centre = [_bp select 0, _bp select 1, 0]; };
    };
    private _grp = createGroup [east, true];
    {
        private _p = [_centre, 60] call SCN_fnc_safe;
        private _v = createVehicle [[_x] call SCN_fnc_cls, _p, [], 0, "NONE"];
        _v setDir random 360;
        [_v, _T get "id", "target"] call SCN_fnc_track;
        [_v, _grp, _T get "id"] call SCN_fnc_crew;
    } forEach (_T get "roles");
    _grp setBehaviour "SAFE";
    ["SPAWN", [["id", _T get "id"], ["kind", _T get "kind"]] + ([_centre] call SCN_fnc_posKV)] call SCN_fnc_log;
    _grp
};

SCN_fnc_spawnInfantry = {
    params ["_T"];
    private _c = [_T get "x", _T get "y", 0];
    private _p = [_c, 400] call SCN_fnc_safe;
    if ((_T get "terrain") == "town") then {
        private _b = [_c, 2] call SCN_fnc_findBuilding;
        if (!isNull _b) then { _p = getPos _b; };
    };
    private _grp = [_p, east, (_T get "roles") apply { [_x] call SCN_fnc_cls }] call BIS_fnc_spawnGroup;
    { [_x, _T get "id", "target_inf"] call SCN_fnc_track } forEach units _grp;
    [_grp, _p, 150, 2, 0.3, 0] call CBA_fnc_taskDefend;
    ["SPAWN", [["id", _T get "id"], ["kind", _T get "kind"]] + ([_p] call SCN_fnc_posKV)] call SCN_fnc_log;
    _grp
};

SCN_fnc_spawnBunker = {
    params ["_T"];
    private _p = [[_T get "x", _T get "y", 0], 400] call SCN_fnc_safe;
    private _b = createVehicle [selectRandom (SCN_C get "bunker"), _p, [], 0, "CAN_COLLIDE"];
    _b setDir random 360;
    [_b, _T get "id", "target"] call SCN_fnc_track;
    private _grp = createGroup [east, true];
    private _hmg = createVehicle [selectRandom (SCN_C get "hmg"), _b getRelPos [4, 0], [], 0, "CAN_COLLIDE"];
    _hmg setDir getDir _b;
    [_hmg, _T get "id", "target"] call SCN_fnc_track;
    [_hmg, _grp, _T get "id"] call SCN_fnc_crew;
    private _inf = [_p, east, (_T get "roles") apply { [_x] call SCN_fnc_cls }] call BIS_fnc_spawnGroup;
    { [_x, _T get "id", "target_inf"] call SCN_fnc_track } forEach units _inf;
    (units _inf) joinSilent _grp;
    [_grp, _p, 40, 2, 0, 1] call CBA_fnc_taskDefend;
    ["SPAWN", [["id", _T get "id"], ["kind", "bunker"]] + ([_p] call SCN_fnc_posKV)] call SCN_fnc_log;
    _grp
};

SCN_fnc_spawnGarrison = {
    params ["_T", ["_civCount", 0], ["_civInside", false]];
    private _c = [_T get "x", _T get "y", 0];
    private _b = [_c, 6] call SCN_fnc_findBuilding;
    if (isNull _b) exitWith {
        ["ERROR", [["id", _T get "id"], ["msg", "no building with 6+ positions; using infantry instead"]]] call SCN_fnc_log;
        [_T] call SCN_fnc_spawnInfantry
    };
    private _bp = (_b buildingPos -1) call BIS_fnc_arrayShuffle;
    private _roles = _T get "roles";
    private _grp = createGroup [east, true];
    {
        if (_forEachIndex < count _bp) then {
            private _pos = _bp select _forEachIndex;
            private _u = _grp createUnit [[_x] call SCN_fnc_cls, _pos, [], 0, "CAN_COLLIDE"];
            _u setPosATL _pos;
            if (random 1 < 0.6) then { _u disableAI "PATH"; };
            _u setUnitPos selectRandom ["UP", "MIDDLE"];
            [_u, _T get "id", "target_inf"] call SCN_fnc_track;
        };
    } forEach _roles;
    if (_civInside) then {
        for "_i" from (count _roles) to ((count _roles) + _civCount - 1) do {
            if (_i < count _bp) then { [_bp select _i] call SCN_fnc_spawnCiv; };
        };
    };
    _grp setBehaviour "AWARE";
    _grp setCombatMode "YELLOW";
    private _p = getPos _b;
    ["SPAWN", [["id", _T get "id"], ["kind", "garrison"], ["building", typeOf _b], ["positions", count _bp]] + ([_p] call SCN_fnc_posKV)] call SCN_fnc_log;
    _grp
};

SCN_fnc_spawnConvoy = {
    params ["_T"];
    private _c = [_T get "x", _T get "y", 0];
    private _roads = _c nearRoads 800;
    if (count _roads == 0) then { _roads = _c nearRoads 2000; };
    if (count _roads == 0) exitWith {
        ["ERROR", [["id", _T get "id"], ["msg", "no road; static vehicles instead"]]] call SCN_fnc_log;
        [_T] call SCN_fnc_spawnVehicles
    };
    private _start = selectRandom _roads;
    private _con = roadsConnectedTo _start;
    private _dir = if (count _con > 0) then { _start getDir (_con select 0) } else { random 360 };
    private _p0 = getPos _start;
    private _destRoads = ([_c, 2500, 4000] call SCN_fnc_ring) nearRoads 1000;
    private _dest = if (count _destRoads > 0) then { getPos (selectRandom _destRoads) } else { [_c, 3000, 3000] call SCN_fnc_ring };
    private _grp = createGroup [east, true];
    private _vehs = [];
    {
        private _p = _p0 getPos [30 * _forEachIndex, _dir + 180];
        private _v = createVehicle [[_x] call SCN_fnc_cls, _p, [], 0, "NONE"];
        _v setDir _dir;
        [_v, _T get "id", "target"] call SCN_fnc_track;
        [_v, _grp, _T get "id"] call SCN_fnc_crew;
        _vehs pushBack _v;
    } forEach (_T get "roles");
    _grp setFormation "COLUMN";
    _grp setBehaviour "SAFE";
    _grp setSpeedMode "LIMITED";
    { _x limitSpeed 30; } forEach _vehs;
    private _wp = _grp addWaypoint [_dest, 0];
    _wp setWaypointType "MOVE";
    private _wp2 = _grp addWaypoint [_p0, 0];
    _wp2 setWaypointType "CYCLE";
    ["SPAWN", [["id", _T get "id"], ["kind", "convoy"], ["dir", round _dir]] + ([_p0] call SCN_fnc_posKV)] call SCN_fnc_log;
    _grp
};

SCN_fnc_spawnAssault = {
    // troops in contact: infantry + IFV that close on the JTAC after two minutes
    params ["_T"];
    private _p = [[_T get "x", _T get "y", 0], 100] call SCN_fnc_safe;
    private _roles = (_T get "roles") select { _x != "ifv" };
    private _grp = [_p, east, _roles apply { [_x] call SCN_fnc_cls }] call BIS_fnc_spawnGroup;
    { [_x, _T get "id", "target_inf"] call SCN_fnc_track } forEach units _grp;
    if ("ifv" in (_T get "roles")) then {
        private _vg = createGroup [east, true];
        private _v = createVehicle [["ifv"] call SCN_fnc_cls, [_p, 80] call SCN_fnc_safe, [], 0, "NONE"];
        [_v, _T get "id", "target"] call SCN_fnc_track;
        [_v, _vg, _T get "id"] call SCN_fnc_crew;
        [_vg, _grp] spawn {
            params ["_vg", "_grp"];
            sleep 150;
            [_vg, getPos SCN_jtac, 200] call CBA_fnc_taskAttack;
        };
    };
    [_grp] spawn {
        params ["_grp"];
        sleep 120;
        ["TIC_START", []] call SCN_fnc_log;
        [_grp, (getPos SCN_jtac) getPos [random 100, random 360], 100] call CBA_fnc_taskAttack;
    };
    ["SPAWN", [["id", _T get "id"], ["kind", "assault"]] + ([_p] call SCN_fnc_posKV)] call SCN_fnc_log;
    _grp
};

SCN_fnc_spawnAD = {
    params ["_ad"];
    private _p = [[_ad get "x", _ad get "y", 0], 200] call SCN_fnc_safe;
    private _grp = createGroup [east, true];
    if ((_ad get "tier") == "manpads") then {
        private _g = [_p, east, (_ad get "roles") apply { [_x] call SCN_fnc_cls }] call BIS_fnc_spawnGroup;
        { [_x, _ad get "id", "ad"] call SCN_fnc_track } forEach units _g;
        (units _g) joinSilent _grp;
        [_grp, _p, 50, 2, 0, 0] call CBA_fnc_taskDefend;
    } else {
        {
            private _v = createVehicle [[_x] call SCN_fnc_cls, [_p, 80] call SCN_fnc_safe, [], 0, "NONE"];
            _v setDir random 360;
            _v setVehicleReportRemoteTargets true;
            _v setVehicleReceiveRemoteTargets true;
            _v setVehicleReportOwnPosition true;
            [_v, _ad get "id", "ad"] call SCN_fnc_track;
            [_v, _grp, _ad get "id"] call SCN_fnc_crew;
        } forEach (_ad get "roles");
    };
    _grp setBehaviour "AWARE";
    _grp setCombatMode "RED";
    ["SPAWN", [["id", _ad get "id"], ["kind", "ad"], ["tier", _ad get "tier"], ["known", _ad get "known"]] + ([_p] call SCN_fnc_posKV)] call SCN_fnc_log;
    _grp
};

SCN_fnc_spawnPatrol = {
    // SQF variable names ignore case: the position must not be called _p, or it overwrites _P
    params ["_patrol"];
    private _c = [_patrol get "x", _patrol get "y", 0];
    private _pos = [_c, _patrol get "r"] call SCN_fnc_safe;
    private _grp = [_pos, east, (_patrol get "roles") apply { [_x] call SCN_fnc_cls }] call BIS_fnc_spawnGroup;
    { [_x, _patrol get "id", "patrol"] call SCN_fnc_track } forEach units _grp;
    [_grp, _c, _patrol get "r", 6, "MOVE", "SAFE", "YELLOW", "LIMITED"] call CBA_fnc_taskPatrol;
    ["SPAWN", [["id", _patrol get "id"], ["kind", "patrol"]] + ([_pos] call SCN_fnc_posKV)] call SCN_fnc_log;
    _grp
};

// ------------------------------------------------------------------ injects

SCN_fnc_notice = {
    // message to the pilot through the bridge if it's running; otherwise log only
    params ["_msg"];
    if (!isNil "bridge_fnc_notice") then { [_msg] call bridge_fnc_notice; };
    ["NOTICE", [["msg", _msg]]] call SCN_fnc_log;
};

SCN_fnc_inject = {
    params ["_inj"];
    private _type = _inj get "type";
    private _T = (SCN_S get "targets") select { (_x get "id") == (_inj get "target") };
    _T = if (count _T > 0) then { _T select 0 } else { (SCN_S get "targets") select 0 };
    private _tc = [_T get "x", _T get "y", 0];
    ["INJECT", [["type", _type], ["target", _T get "id"]]] call SCN_fnc_log;
    switch (_type) do {
        case "contact": {
            private _p = [600, 900] call SCN_fnc_noLosPos;
            private _g = [_p, east, ["rifleman", "rifleman", "mg", "rifleman"] apply { [_x] call SCN_fnc_cls }] call BIS_fnc_spawnGroup;
            { [_x, "HUNT", "patrol"] call SCN_fnc_track } forEach units _g;
            private _wp = _g addWaypoint [(getPos SCN_jtac) getPos [random 150, random 360], 50];
            _wp setWaypointType "SAD";
            _g setBehaviour "AWARE";
            ["SPAWN", [["id", "HUNT"], ["kind", "hunter"]] + ([_p] call SCN_fnc_posKV)] call SCN_fnc_log;
        };
        case "laser_fail": {
            [] spawn {
                waitUntil { sleep 1; SCN_over || { !isNull laserTarget SCN_jtac } };
                if (SCN_over) exitWith {};
                sleep 3;
                [SCN_jtac, binocular SCN_jtac] remoteExec ["removeWeapon", SCN_jtac];
                ["Your laser designator has been damaged."] remoteExec ["hint", SCN_jtac];
                ["INJECT_FIRED", [["type", "laser_fail"]]] call SCN_fnc_log;
            };
        };
        case "radio_fail": {
            ["Your long-range radio is damaged. House rule: NORDO on TAD until you replace it or 5 minutes pass."] remoteExec ["hint", SCN_jtac];
        };
        case "wounded": {
            if (isClass (configFile >> "CfgPatches" >> "ace_medical")) then {
                [SCN_jtac, 0.25, "LeftLeg", "bullet"] remoteExec ["ace_medical_fnc_addDamageToUnit", SCN_jtac];
            } else {
                [SCN_jtac, (damage SCN_jtac) + 0.25] remoteExec ["setDamage", SCN_jtac];
            };
            ["You've been hit by a stray round."] remoteExec ["hint", SCN_jtac];
        };
        case "target_moves": {
            private _g = SCN_groups getOrDefault [_T get "id", grpNull];
            if (!isNull _g) then {
                { _x enableAI "PATH"; } forEach units _g;
                private _roads = ([_tc, 1200, 2000] call SCN_fnc_ring) nearRoads 800;
                private _dest = if (count _roads > 0) then { getPos (selectRandom _roads) } else { [_tc, 1500, 1500] call SCN_fnc_ring };
                private _wp = _g addWaypoint [_dest, 0];
                _wp setWaypointType "MOVE";
                _g setCurrentWaypoint _wp;
                _g setBehaviour "AWARE";
            };
        };
        case "friendly_near": {
            private _p = [_tc, 150, 250] call SCN_fnc_ring;
            private _g = [_p, west, (SCN_C get "friendly") + (SCN_C get "friendly")] call BIS_fnc_spawnGroup;
            { [_x, "FRIENDLY", "friendly"] call SCN_fnc_track } forEach units _g;
            private _wp = _g addWaypoint [_tc, 50];
            _wp setWaypointType "MOVE";
            _g setBehaviour "AWARE";
            ["SPAWN", [["id", "FRIENDLY"], ["kind", "friendly"]] + ([_p] call SCN_fnc_posKV)] call SCN_fnc_log;
        };
        case "civilians": {
            for "_i" from 1 to 4 do { [[_tc, 50, 150] call SCN_fnc_ring, true] call SCN_fnc_spawnCiv; };
        };
        case "weather": {
            120 setOvercast 0.9;
            120 setFog 0.35;
        };
        case "ir_decoy": {
            private _p = [_tc, 100, 200] call SCN_fnc_ring;
            private _s = createVehicle [selectRandom (SCN_C get "ir_strobe"), _p, [], 0, "CAN_COLLIDE"];
            ["SPAWN", [["id", "IRDECOY"], ["kind", "ir_decoy"], ["class", typeOf _s]] + ([_p] call SCN_fnc_posKV)] call SCN_fnc_log;
        };
        case "jet_hit": {
            private _p = [_tc, 1000, 2000] call SCN_fnc_ring;
            private _ad = createHashMapFromArray [["id", "POPUP"], ["tier", "manpads"], ["roles", ["aa_soldier", "aa_soldier"]], ["x", _p select 0], ["y", _p select 1], ["known", false]];
            [_ad] call SCN_fnc_spawnAD;
        };
        case "rtb": {
            ["INJECT: BINGO fuel. Tell the JTAC and RTB in 5 minutes."] call SCN_fnc_notice;
        };
    };
};

SCN_fnc_end = {
    params [["_why", "manual"]];
    if (SCN_over) exitWith {};
    SCN_over = true;
    private _cats = SCN_units apply { [_x getVariable ["scn_cat", "?"], alive _x] };
    private _count = {
        params ["_cat", "_alive"];
        { (_x select 0) == _cat && (_x select 1) == _alive } count _cats
    };
    ["END", [
        ["reason", _why],
        ["targets_dead", ["target", false] call _count], ["targets_alive", ["target", true] call _count],
        ["inf_dead", ["target_inf", false] call _count], ["inf_alive", ["target_inf", true] call _count],
        ["civ_dead", ["civilian", false] call _count], ["friendly_dead", ["friendly", false] call _count],
        ["jtac_alive", alive SCN_jtac]
    ]] call SCN_fnc_log;
    [format ["Scenario over (%1). Save the RPT and run tools/score.py.", _why]] remoteExec ["hint", 0];
    // Bivouac progression (arma/progression): JTAC alive, no friendly or civilian dead, 75% of targets destroyed.
    // score.py grades safety (clearance, ABORT, danger close) after the fact: if it fails you, run PROG_fnc_revokeLast.
    if (!isNil "PROG_fnc_missionEnd") then {
        private _tDead = ["target", false] call _count; private _tAlive = ["target", true] call _count;
        private _iDead = ["target_inf", false] call _count; private _iAlive = ["target_inf", true] call _count;
        private _tot = _tDead + _tAlive + _iDead + _iAlive;
        private _frac = 1;
        if (_tot > 0) then { _frac = (_tDead + _iDead) / _tot; };
        private _civ = ["civilian", false] call _count; private _fr = ["friendly", false] call _count;
        private _ok = alive SCN_jtac && _civ == 0 && _fr == 0 && _frac >= 0.75;
        private _msg = ["", format ["JTAC alive: %1, civilians dead: %2, friendlies dead: %3, targets destroyed: %4 percent", alive SCN_jtac, _civ, _fr, round (_frac * 100)]] select !_ok;
        [["cas"], _ok, _msg] call PROG_fnc_missionEnd;
    };
};

// ------------------------------------------------------------------ start

// date and weather (match these in the DCS mission editor: see the pilot card)
setDate (_scn get "date");
private _w = _scn get "weather";
0 setOvercast (_w get "overcast");
0 setFog (_w get "fog");
private _ms = (_w get "wind_kt") * 0.514;
private _wd = _w get "wind_dir";            // direction the wind blows FROM
setWind [-_ms * sin _wd, -_ms * cos _wd, true];
forceWeatherChange;

// find the JTAC (first human player) and put him at his start
waitUntil { sleep 1; count (allPlayers - entities "HeadlessClient_F") > 0 };
SCN_jtac = (allPlayers - entities "HeadlessClient_F") select 0;
private _J = _scn get "jtac";
private _jp = [[_J get "x", _J get "y", 0], 150] call SCN_fnc_safe;
SCN_jtac setPos _jp;
{
    if (_x != SCN_jtac) then { _x setPos (_jp getPos [10, random 360]); };
} forEach (allPlayers - entities "HeadlessClient_F");
["START", [["mission_time", SCN_t0 toFixed 1], ["mode", _scn get "mode"], ["difficulty", _scn get "difficulty"], ["seed", _scn get "seed"], ["laser_code", _scn get "laser_code"], ["jtac", name SCN_jtac]] + ([_jp] call SCN_fnc_posKV)] call SCN_fnc_log;

private _brief = format [
    "Event %1, difficulty %2, seed %3.<br/>Your mission card (card_jtac.md) has the intel, laser code %4 and lines 1-3.<br/>Time limit %5 min.",
    _scn get "mode", _scn get "difficulty", _scn get "seed", _scn get "laser_code", _scn get "time_limit_min"
];
[SCN_jtac, ["Diary", ["Scenario", _brief]]] remoteExec ["createDiaryRecord", SCN_jtac];

// targets
{
    private _T = _x;
    private _civ = SCN_S get "civilians";
    private _g = switch (_T get "kind") do {
        case "vehicles": { [_T] call SCN_fnc_spawnVehicles };
        case "bunker":   { [_T] call SCN_fnc_spawnBunker };
        case "infantry": { [_T] call SCN_fnc_spawnInfantry };
        case "convoy":   { [_T] call SCN_fnc_spawnConvoy };
        case "garrison": {
            if (_forEachIndex == 0) then { [_T, _civ get "count", _civ get "inside"] call SCN_fnc_spawnGarrison } else { [_T] call SCN_fnc_spawnGarrison };
        };
        case "assault":  { [_T] call SCN_fnc_spawnAssault };
        default          { [_T] call SCN_fnc_spawnVehicles };
    };
    SCN_groups set [_T get "id", _g];
} forEach (_scn get "targets");

// civilians around the first target (when they aren't inside the building)
private _civ = _scn get "civilians";
if ((_civ get "count") > 0 && !(_civ get "inside")) then {
    private _T1 = (_scn get "targets") select 0;
    for "_i" from 1 to (_civ get "count") do {
        [[[_T1 get "x", _T1 get "y", 0], 50, 300] call SCN_fnc_ring, true] call SCN_fnc_spawnCiv;
    };
};

{ [_x] call SCN_fnc_spawnAD } forEach (_scn get "ad");
{ [_x] call SCN_fnc_spawnPatrol } forEach (_scn get "patrols");

// JTAC tracking: position every 10 s, laser every second, hits and death
SCN_jtac addEventHandler ["Hit", {
    params ["_unit", "_source", "_damage", "_inst"];
    private _p = getPosASL _unit;
    ["JTAC_HIT", [["by", typeOf _source], ["inst", typeOf _inst], ["dmg", _damage toFixed 2], ["x", (_p select 0) toFixed 1], ["y", (_p select 1) toFixed 1]]] call SCN_fnc_log;
}];
SCN_jtac addEventHandler ["Killed", {
    params ["_unit", "_killer", "_inst"];
    ["JTAC_KILLED", [["by", typeOf _killer], ["inst", typeOf _inst]]] call SCN_fnc_log;
}];
["ace_unconscious", {
    params ["_unit", "_state"];
    if (_unit == SCN_jtac) then { ["JTAC_UNCONSCIOUS", [["state", _state]]] call SCN_fnc_log; };
}] call CBA_fnc_addEventHandler;

[] spawn {
    while { !SCN_over } do {
        private _p = getPosASL SCN_jtac;
        ["JTAC", [["x", (_p select 0) toFixed 1], ["y", (_p select 1) toFixed 1], ["z", (_p select 2) toFixed 1], ["alive", alive SCN_jtac]]] call SCN_fnc_log;
        sleep 10;
    };
};
[] spawn {
    private _was = false;
    while { !SCN_over } do {
        private _lt = laserTarget SCN_jtac;
        private _on = !isNull _lt;
        if (_on != _was) then { [["LASER_OFF", "LASER_ON"] select _on, []] call SCN_fnc_log; _was = _on; };
        if (_on) then {
            private _p = getPosASL _lt;
            ["LASER", [["x", (_p select 0) toFixed 1], ["y", (_p select 1) toFixed 1], ["z", (_p select 2) toFixed 1]]] call SCN_fnc_log;
        };
        sleep 1;
    };
};

// JTAC log keys: press as you SAY the call, so the scoring tool knows when you cleared.
// Assign the keys once in Options > Controls > Configure Addons > "Bridge training".
if (hasInterface) then {
    private _keys = [
        ["scn_checkin", "Log: CHECK-IN (aircraft checked in)", "CHECK_IN"],
        ["scn_cleared_hot", "Log: CLEARED HOT", "CLEARED_HOT"],
        ["scn_cleared_engage", "Log: CLEARED TO ENGAGE (Type 3)", "CLEARED_TO_ENGAGE"],
        ["scn_abort", "Log: ABORT", "ABORT"],
        ["scn_cte_end", "Log: Type 3 window closed / attack complete", "CTE_END"],
        ["scn_danger_close", "Log: DANGER CLOSE accepted (initials given)", "DANGER_CLOSE"]
    ];
    {
        _x params ["_id", "_title", "_ev"];
        ["Bridge training", _id, [_title, "Logs the call for tools/score.py"],
            compile format ["['%1', []] call SCN_fnc_log; hintSilent '%2 logged'; false", _ev, _title], {}, [0, [false, false, false]]] call CBA_fnc_addKeybind;
    } forEach _keys;
};

// injects on their timers
{
    _x spawn {
        private _inj = _this;
        waitUntil { sleep 1; SCN_over || { (time - SCN_t0) >= 60 * (_inj get "t_min") } };
        if (!SCN_over) then { [_inj] call SCN_fnc_inject; };
    };
} forEach (_scn get "injects");

// end conditions
[] spawn {
    private _limit = 60 * (SCN_S get "time_limit_min");
    waitUntil {
        sleep 5;
        private _tgt = SCN_units select { (_x getVariable ["scn_cat", ""]) in ["target", "target_inf"] };
        private _alive = { alive _x } count _tgt;
        SCN_over
        || { (time - SCN_t0) > _limit }
        || { !alive SCN_jtac }
        || { count _tgt > 0 && { _alive <= 0.2 * count _tgt } }
    };
    private _why = switch (true) do {
        case (SCN_over): { "manual" };
        case (!alive SCN_jtac): { "jtac_killed" };
        case ((time - SCN_t0) > _limit): { "time_limit" };
        default { "targets_destroyed" };
    };
    [_why] call SCN_fnc_end;
};
