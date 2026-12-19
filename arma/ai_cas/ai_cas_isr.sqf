/*
    ai_cas_isr.sqf  -  ISR drone for buddy nights (docs/design/ai-cas-pilot.md section 8)

    Load after ai_cas_init.sqf (it uses the same extension link):
        [] execVM "ai_cas\ai_cas_init.sqf";
        [] execVM "ai_cas\ai_cas_isr.sqf";
    Then run the voice service with --isr so your calls go to the drone, not the jet.

    Ladder (tier from your Bivouac progress: MQ-9 parts collected; 0 without progression):
        0 Raven (hand-launched near you)  1 ScanEagle  2 Shadow (IR sparkle)  3 MQ-9 (laser designation)
    A tier whose model isn't in your mods uses the next model down the list with that tier's limits.

    Voice tasks (isr_task): orbit, slew, track, sparkle, snake, stop, bda, rtb, launch.
    Events back (isr_event): up, on_station, tracking, no_track, sparkle, bda, bingo, lost_link, rtb, cant.
    Range and endurance are enforced: past the range the link drops and the drone flies home.
    UNTESTED IN GAME. First-run checks: ai_cas/README.md.
*/
if (!isServer) exitWith {};

if (isNil "isr_cfg") then {
    isr_cfg = createHashMapFromArray [
        // [name, class candidates, range m, minutes, orbit alt AGL, orbit radius, laser: 0 none / 1 IR sparkle / 2 designate]
        ["tiers", [
            ["Raven",     ["kw:raven", "kw:rq-11", "B_UAV_01_F"],                                    8000,  25,  150,  250, 0],
            ["ScanEagle", ["kw:scaneagle", "kw:scan eagle", "B_UAV_02_dynamicLoadout_F"],        40000,  90, 1500, 1500, 0],
            ["Shadow",    ["kw:rq-7", "kw:shadow", "B_UAV_02_dynamicLoadout_F"],                 60000,  90, 2500, 2000, 1],
            ["MQ-9",      ["kw:mq-9", "kw:mq9", "kw:reaper", "B_UAV_02_dynamicLoadout_F"],      200000, 180, 4500, 3000, 2]
        ]],
        ["tier", -1],              // -1 = from progression; 0-3 to force a tier
        ["laser_code", 1688],
        ["callsign", "Overlord"],
        ["track_radius", 150],
        ["bda_radius", 200]
    ];
};

isr_uav = objNull; isr_point = []; isr_laser = objNull; isr_sparkle = false; isr_snake = false;

// a JSON string literal: quotes and backslashes escaped, control characters made spaces
isr_fnc_jsonStr = {
    params ["_s"];
    private _o = [34];
    { if (_x == 34 || { _x == 92 }) then { _o pushBack 92; _o pushBack _x } else { _o pushBack ([_x, 32] select (_x < 32)) } } forEach toArray _s;
    _o pushBack 34;
    toString _o
};

isr_fnc_send = {
    params ["_ev", ["_kv", []]];
    private _data = (_kv apply {
        private _v = _x select 1;
        format ['%1:%2', [_x select 0] call isr_fnc_jsonStr, if (_v isEqualType "") then { [_v] call isr_fnc_jsonStr } else { if (_v isEqualType true) then { ["false", "true"] select _v } else { str _v } }]
    }) joinString ",";
    "bridge" callExtension ["cas_send", [format ['{"t":"isr_event","ev":"%1","data":{%2}}', _ev, _data]]];
    diag_log text format ["[ISR]|%1|%2|%3", time toFixed 2, _ev, (_kv apply { format ["%1=%2", _x select 0, _x select 1] }) joinString ";"];
};

isr_fnc_tier = {
    private _t = isr_cfg get "tier";
    if (_t >= 0) exitWith { _t min 3 };
    if (!isNil "camp_state") exitWith { (camp_state getOrDefault ["isr", 0]) min 3 };   // campaign decides
    if (isNil "PROG_fnc_load") exitWith { 0 };
    private _s = call PROG_fnc_load;
    // design 8: every MQ-9 part moves the ladder up a step; the full set (or the built asset) is the MQ-9
    private _n = count (_s getOrDefault ["parts", []]);
    if ((_s getOrDefault ["assets", []]) isNotEqualTo []) exitWith { 3 };
    [0, 1, 1, 2, 2, 3] select (_n min 5)
};

isr_fnc_class = {
    params ["_tier"];
    private _tiers = isr_cfg get "tiers";
    private _cls = "";
    for "_i" from _tier to 0 step -1 do {
        if (_cls == "") then { _cls = [(_tiers select _i) select 1, "CfgVehicles", "Air"] call aicas_fnc_findClass };
    };
    _cls
};

isr_fnc_posFrom = {
    // isr_task fields -> position: grid.digits / grid.trp like the 9-line, or "jtac"
    params ["_h"];
    private _p = [_h] call aicas_fnc_targetPos;
    if (_p isEqualTo []) then {
        private _j = call aicas_fnc_jtac;
        _p = if (isNull _j) then { [] } else { getPosATL _j };
    };
    _p
};

isr_fnc_launch = {
    if (!isNull isr_uav && { alive isr_uav }) exitWith { ["up", [["already", true]]] call isr_fnc_send };
    private _tier = call isr_fnc_tier;
    (isr_cfg get "tiers" select _tier) params ["_name", "_c", "_range", "_min", "_alt", "_rad", "_laser"];
    private _cls = [_tier] call isr_fnc_class;
    if (_cls == "") exitWith { ["cant", [["why", "no UAV class in your mods"]]] call isr_fnc_send };
    private _j = call aicas_fnc_jtac;
    if (isNull _j) exitWith { ["cant", [["why", "no JTAC"]]] call isr_fnc_send };
    // Raven launches from your position; the rest arrive from 8 km out
    private _home = if (_tier == 0) then { getPosATL _j } else { (getPosATL _j) getPos [8000, random 360] };
    private _sp = +_home; _sp set [2, _alt min 300];
    private _u = createVehicle [_cls, _sp, [], 0, "FLY"];
    createVehicleCrew _u;
    { _u setPylonLoadout [_forEachIndex + 1, ""] } forEach getPylonMagazines _u;   // ISR only, no weapons
    (group _u) setCombatMode "BLUE";
    _u flyInHeight _alt;
    _u setVariable ["isr", createHashMapFromArray [["tier", _tier], ["name", _name], ["home", _home], ["range", _range], ["end", time + 60 * _min], ["alt", _alt], ["rad", _rad], ["laser", _laser]]];
    _u addEventHandler ["Killed", { ["lost_link", [["why", "shot down"]]] call isr_fnc_send; isr_uav = objNull }];
    isr_uav = _u;
    publicVariable "isr_uav";
    if (!isNil "PROG_fnc_isrConnect") then { [_u] remoteExec ["PROG_fnc_isrConnect", _j] } else { _j connectTerminalToUAV _u };
    ["up", [["tier", _tier], ["model", _name], ["class", _cls], ["range_km", round (_range / 1000)], ["minutes", _min]] + (if (isNil "aicas_fnc_clock") then { [] } else { [["until", [60 * _min] call aicas_fnc_clock]] })] call isr_fnc_send;
    [getPosATL _j, _rad, _alt] call isr_fnc_orbit;
};

isr_fnc_orbit = {
    params ["_pos", ["_rad", -1], ["_alt", -1]];
    if (isNull isr_uav) exitWith {};
    private _st = isr_uav getVariable "isr";
    if (_rad <= 0) then { _rad = _st get "rad" };
    if (_alt <= 0) then { _alt = _st get "alt" };
    if ((_st get "home") distance2D _pos > (_st get "range")) exitWith {
        ["cant", [["why", "out of range"], ["range_km", round ((_st get "range") / 1000)]]] call isr_fnc_send;
    };
    private _g = group isr_uav;
    { deleteWaypoint _x } forEachReversed waypoints _g;
    private _wp = _g addWaypoint [_pos, 0];
    _wp setWaypointType "LOITER"; _wp setWaypointLoiterType "CIRCLE_L"; _wp setWaypointLoiterRadius _rad;
    isr_uav flyInHeight _alt;
    isr_point = AGLToASL _pos;
    isr_uav lockCameraTo [isr_point, [0], true];
    ["on_station", [["x", (_pos select 0) toFixed 0], ["y", (_pos select 1) toFixed 0], ["radius", _rad], ["alt", _alt]]] call isr_fnc_send;
};

isr_fnc_laserOff = {
    if (!isNull isr_laser) then { deleteVehicle isr_laser; isr_laser = objNull };
    isr_sparkle = false; isr_snake = false;
    publicVariable "isr_sparkle";
};

isr_fnc_onTask = {
    params ["_h"];
    private _c = _h getOrDefault ["cmd", ""];
    if (_c != "launch" && { isNull isr_uav || { !alive isr_uav } }) exitWith { ["cant", [["why", "no drone up"], ["cmd", _c]]] call isr_fnc_send };
    switch (_c) do {
        case "launch": { call isr_fnc_launch };
        case "orbit": { [[_h] call isr_fnc_posFrom, _h getOrDefault ["radius", -1], _h getOrDefault ["alt", -1]] call isr_fnc_orbit };
        case "slew": {
            private _p = [_h] call isr_fnc_posFrom;
            isr_point = AGLToASL _p; isr_uav lockCameraTo [isr_point, [0], true];
            ["on_station", [["slew", true]]] call isr_fnc_send;
        };
        case "track": {
            private _p = if (isr_point isEqualTo []) then { [_h] call isr_fnc_posFrom } else { ASLToAGL isr_point };
            private _near = (_p nearEntities [["Man", "LandVehicle"], isr_cfg get "track_radius"]) select { alive _x && ((call aicas_fnc_side) getFriend (side group _x)) < 0.6 };
            if (_near isEqualTo []) exitWith { ["no_track", []] call isr_fnc_send };
            private _o = _near select 0;
            isr_uav lockCameraTo [_o, [0], true];
            isr_track = _o;
            ["tracking", [["what", getText (configOf _o >> "displayName")]]] call isr_fnc_send;
        };
        case "sparkle";
        case "snake": {
            private _lvl = (isr_uav getVariable "isr") get "laser";
            if (_lvl == 0) exitWith { ["cant", [["why", "no laser on this drone"]]] call isr_fnc_send };
            if (isr_point isEqualTo []) exitWith { ["cant", [["why", "no point to mark"]]] call isr_fnc_send };
            isr_sparkle = true; isr_snake = (_c == "snake");
            publicVariable "isr_sparkle"; publicVariable "isr_snake";
            if (_lvl == 2 && { isNull isr_laser }) then {
                // designation: a laser spot the AI pilot (and your LGBs) can use, on isr_cfg's code
                isr_laser = createVehicle ["LaserTargetW", ASLToAGL isr_point, [], 0, "CAN_COLLIDE"];
                isr_laser setVariable ["ace_laser_code", isr_cfg get "laser_code", true];
            };
            ["sparkle", [["snake", isr_snake], ["designating", _lvl == 2]]] call isr_fnc_send;
        };
        case "stop": { call isr_fnc_laserOff; ["sparkle", [["off", true]]] call isr_fnc_send };
        case "bda": {
            private _p = if (isr_point isEqualTo []) then { getPosATL isr_uav } else { ASLToAGL isr_point };
            private _r = isr_cfg get "bda_radius";
            private _deadV = { !alive _x } count (nearestObjects [_p, ["LandVehicle", "StaticWeapon"], _r]);
            private _deadM = { !alive _x && { _x distance2D _p < _r } } count allDeadMen;
            private _alive = { alive _x && ((call aicas_fnc_side) getFriend (side group _x)) < 0.6 } count (_p nearEntities [["Man", "LandVehicle"], _r]);
            ["bda", [["vehicles_destroyed", _deadV], ["dead", _deadM], ["enemy_moving", _alive]]] call isr_fnc_send;
        };
        case "rtb": {
            call isr_fnc_laserOff;
            private _home = (isr_uav getVariable "isr") get "home";
            (group isr_uav) move _home;
            ["rtb", []] call isr_fnc_send;
            [isr_uav] spawn { params ["_u"]; sleep 90; { deleteVehicle _x } forEach crew _u; deleteVehicle _u };
            isr_uav = objNull;
        };
        default { ["cant", [["why", "unknown task"], ["cmd", _c]]] call isr_fnc_send };
    };
};

// the AI pilot treats the drone's designation like a JTAC laser
if (!isNil "aicas_fnc_spotNear") then {
    aicas_fnc_spotNear_ground = aicas_fnc_spotNear;
    aicas_fnc_spotNear = {
        params ["_pos"];
        private _r = [_pos] call aicas_fnc_spotNear_ground;
        if (isNull (_r select 0) && { !isNull isr_laser } && { isr_laser distance2D _pos < (aicas_cfg get "spot_radius") }) then {
            _r = [isr_laser, isr_cfg get "laser_code"];
        };
        _r
    };
};

// watchdog: range, endurance, moving laser spot
[] spawn {
    while { true } do {
        sleep 0.5;
        if (!isNull isr_uav && { alive isr_uav }) then {
            private _st = isr_uav getVariable "isr";
            if ((_st get "home") distance2D isr_uav > (_st get "range")) exitWith {
                ["lost_link", [["why", "out of range"]]] call isr_fnc_send;
                [createHashMapFromArray [["cmd", "rtb"]]] call isr_fnc_onTask;
            };
            if (time > (_st get "end")) exitWith {
                ["bingo", []] call isr_fnc_send;
                [createHashMapFromArray [["cmd", "rtb"]]] call isr_fnc_onTask;
            };
            if (!isNil "isr_track" && { !isNull isr_track } && { alive isr_track }) then { isr_point = getPosASL isr_track };
            if (isNil "isr_pointSent" || { isr_pointSent isNotEqualTo isr_point }) then { isr_pointSent = +isr_point; publicVariable "isr_point" };
            if (!isNull isr_laser && { isr_point isNotEqualTo [] }) then { isr_laser setPosASL isr_point };
            if (isr_sparkle) then {
                isr_beam = [getPosASL isr_uav, if (isr_snake) then { isr_point vectorAdd [(sin (time * 180)) * 8, (cos (time * 140)) * 8, 0] } else { isr_point }];
                publicVariable "isr_beam";
            };
        };
    };
};

// every client draws the IR sparkle (visible on NVGs only)
[[], {
    if (!hasInterface) exitWith {};
    addMissionEventHandler ["Draw3D", {
        if (isNil "isr_sparkle" || { !isr_sparkle } || { isNil "isr_beam" }) exitWith {};
        isr_beam params ["_from", "_to"];
        private _dir = vectorNormalized (_to vectorDiff _from);
        drawLaser [_from, _dir, [1000, 1000, 1000], [], 0.6, 1.5, (_from vectorDistance _to) + 5, true];
    }];
}] remoteExec ["call", 0, true];

diag_log text "[ISR]|0|INIT|";
