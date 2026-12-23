/*
    kh_run.sqf  -  build and run one randomized kill house (Volume 9 CQB-18 and up)

    Usage (Eden preview or a hosted mission, run on your own machine):
        call compile preprocessFileLineNumbers "killhouse\kh_layout.sqf";
        [KH_LAYOUT] execVM "killhouse\kh_run.sqf";

    kh_layout.sqf comes from tools/killhouse_gen.py. Copy a new one in for every run.

    Where it builds: at the marker "kh_origin" if the mission has one (marker
    position = SW corner of the house, marker direction = the house's "north"),
    otherwise 40 m in front of you. Pick FLAT ground; it warns if it isn't.

    You start outside the entry, facing in. The run ends when:
      - every hostile is dead and you walk back out of the entry (reason=clear)
      - you die or go unconscious (reason=died)
      - 3 x par runs out (reason=timeout)
      - you press the "End run" key (reason=manual)

    Keys (CBA, change them in Options > Controls > Configure Addons > "Kill House"):
      Ctrl+G   call GLASS     (press it as you say it)
      Ctrl+L   call LAST MAN  (logged, not scored yet)
      Ctrl+End end the run
    Without CBA the same three are scroll-wheel actions.

    Every event goes to the RPT log:
        [KH]|<seconds since start>|<EVENT>|key=value;key=value
    Positions are house-local metres (x east, y north from the SW corner), the
    same frame as layout.json. tools/killhouse_score.py reads them.

    UNTESTED IN GAME (written while the PC was away). First-run checks are in
    killhouse/README.md.
*/
params [["_layoutMap", createHashMap, [createHashMap]]];
if (!hasInterface) exitWith {};
if (count _layoutMap == 0) exitWith { hint "Kill house: no layout. Load kh_layout.sqf first."; };

// ------------------------------------------------------------------ classes (edit to taste)
private _classMap = call compile preprocessFileLineNumbers "killhouse\kh_classes.sqf";

// ------------------------------------------------------------------ clean up a previous run
if (!isNil "KH_objects") then { { deleteVehicle _x } forEach KH_objects; };
if (!isNil "KH_units") then { { deleteVehicle _x } forEach KH_units; };
if (!isNil "KH_groups") then { { deleteGroup _x } forEach KH_groups; };
if (!isNil "KH_actions") then { { player removeAction _x } forEach KH_actions; };
KH_objects = []; KH_units = []; KH_groups = []; KH_actions = [];
KH_L = _layoutMap;
KH_over = false;
KH_civHits = 0;
KH_alert = false;

// ------------------------------------------------------------------ frame
private _origin = [];
private _dir = 0;
if (getMarkerColor "kh_origin" != "") then {
    _origin = getMarkerPos "kh_origin";
    _dir = markerDir "kh_origin";
} else {
    _dir = getDir player;
    _origin = player getPos [40, _dir];
    // put the entry (west side, local x = 0) roughly in front of you:
    // the house's local +x points along your view, so rotate the frame by -90.
    _dir = _dir - 90;
    private _sz = _layoutMap get "size_m";
    _origin = _origin getPos [(_sz select 1) / 2, _dir + 180];
};
KH_o = [_origin select 0, _origin select 1];
KH_d = _dir;

// local (x east, y north) -> world [x, y]
KH_fnc_toWorld = {
    params ["_lx", "_ly"];
    private _c = cos KH_d; private _s = sin KH_d;
    [(KH_o select 0) + _lx * _c + _ly * _s, (KH_o select 1) - _lx * _s + _ly * _c]
};
// world -> local
KH_fnc_toLocal = {
    params ["_p"];
    private _wx = (_p select 0) - (KH_o select 0);
    private _wy = (_p select 1) - (KH_o select 1);
    private _c = cos KH_d; private _s = sin KH_d;
    [_wx * _c - _wy * _s, _wx * _s + _wy * _c]
};

KH_t0 = time;
KH_fnc_log = {
    params ["_ev", ["_kv", []]];
    private _parts = _kv apply { format ["%1=%2", _x select 0, _x select 1] };
    diag_log text format ["[KH]|%1|%2|%3", (time - KH_t0) toFixed 2, _ev, _parts joinString ";"];
};
KH_fnc_xy = {
    params ["_unit"];
    private _l = [getPosATL _unit] call KH_fnc_toLocal;
    [["x", (_l select 0) toFixed 2], ["y", (_l select 1) toFixed 2]]
};

// ------------------------------------------------------------------ flatness check
private _sz = _layoutMap get "size_m";
private _hs = [[0, 0], [_sz select 0, 0], [0, _sz select 1], _sz] apply {
    getTerrainHeightASL ((_x call KH_fnc_toWorld) + [0])
};
private _slope = (selectMax _hs) - (selectMin _hs);
if (_slope > 0.6) then {
    systemChat format ["Kill house: ground varies by %1 m across the house. Walls may float or sink; move the kh_origin marker to flatter ground.", _slope toFixed 1];
};

// ------------------------------------------------------------------ walls
private _measure = {
    params ["_cls"];
    private _o = _cls createVehicleLocal [0, 0, 0];
    private _bb = boundingBoxReal _o;
    deleteVehicle _o;
    ((_bb select 1 select 0) - (_bb select 0 select 0)) max 0.5
};
private _panelLen = createHashMapFromArray [
    ["wall", [_classMap get "wall"] call _measure],
    ["glass", [_classMap get "glass"] call _measure]
];
{
    private _w = _x;
    private _type = _w get "type";
    private _cls = _classMap get _type;
    private _len = _panelLen get _type;
    private _a = _w get "a"; private _b = _w get "b";
    private _segLen = (_a distance2D _b);
    private _n = ceil ((_segLen / _len) - 0.05) max 1;
    private _alongX = (_a select 1) == (_b select 1);
    for "_i" from 0 to (_n - 1) do {
        private _f = (_i + 0.5) / _n;
        private _lx = (_a select 0) + ((_b select 0) - (_a select 0)) * _f;
        private _ly = (_a select 1) + ((_b select 1) - (_a select 1)) * _f;
        private _wp = [_lx, _ly] call KH_fnc_toWorld;
        private _o = createVehicle [_cls, _wp + [0], [], 0, "CAN_COLLIDE"];
        _o setDir (KH_d + (if (_alongX) then { 0 } else { 90 }));
        _o setPosATL (_wp + [0]);
        _o setVectorUp [0, 0, 1];
        _o allowDamage false;
        KH_objects pushBack _o;
    };
} forEach (_layoutMap get "walls");

// ------------------------------------------------------------------ lookups
KH_cellRegion = createHashMap;
KH_regionKind = createHashMap;
{
    private _r = _x;
    KH_regionKind set [_r get "id", _r get "kind"];
    { KH_cellRegion set [format ["%1,%2", _x select 0, _x select 1], _r get "id"] } forEach (_r get "cells");
} forEach (_layoutMap get "regions");
KH_cell = _layoutMap get "cell";
KH_doors = _layoutMap get "doors";
KH_par = _layoutMap get "par_s";

// ------------------------------------------------------------------ people
private _skill = _layoutMap get "ai_skill";
private _gE = createGroup [east, true];
private _gC = createGroup [civilian, true];
KH_groups append [_gE, _gC];
KH_hostiles = [];
KH_roamers = [];
{
    private _p = _x;
    private _side = _p get "side";
    private _wp = (_p get "pos") call KH_fnc_toWorld;
    private _cls = selectRandom (_classMap get (if (_side == "EAST") then { "hostile" } else { "civilian" }));
    private _u = (if (_side == "EAST") then { _gE } else { _gC }) createUnit [_cls, _wp + [0], [], 0, "CAN_COLLIDE"];
    _u setPosATL (_wp + [0]);
    _u setDir (KH_d + (_p get "dir"));
    _u setVariable ["kh_id", _p get "id"];
    _u setVariable ["kh_side", _side];
    KH_units pushBack _u;
    if (_side == "EAST") then {
        _u setSkill _skill;
        _u setSkill ["spotDistance", _skill * 0.8];
        _u setSkill ["aimingAccuracy", _skill * 0.6];
        _u setUnitPos (_p get "stance");
        if ((_p get "behaviour") == "roam") then {
            KH_roamers pushBack _u;
        } else {
            _u disableAI "PATH";
        };
        _u addEventHandler ["FiredNear", { KH_alert = true; }];
        KH_hostiles pushBack _u;
    } else {
        _u disableAI "PATH";
        _u setUnitPos (_p get "stance");
        _u setBehaviour "CARELESS";
        _u addEventHandler ["Hit", {
            params ["_unit", "_source", "_damage", "_inst"];
            if (_inst == player || _source == player) then {
                KH_civHits = KH_civHits + 1;
                ["CIVHIT", [["id", _unit getVariable "kh_id"]] + ([_unit] call KH_fnc_xy)] call KH_fnc_log;
            };
        }];
    };
    _u addEventHandler ["Killed", {
        params ["_unit", "_killer", "_inst"];
        private _by = if (_inst == player || _killer == player) then { "player" } else { "other" };
        ["KILL", [["id", _unit getVariable "kh_id"], ["side", _unit getVariable "kh_side"], ["by", _by]] + ([_unit] call KH_fnc_xy)] call KH_fnc_log;
    }];
} forEach (_layoutMap get "people");
_gE setCombatMode "RED";
_gE setBehaviour "COMBAT";

// ------------------------------------------------------------------ player start
private _entry = _layoutMap get "entry";
private _start = (_entry get "outside") call KH_fnc_toWorld;
player setPosATL (_start + [0]);
player setDir (KH_d + 90);

KH_fnc_end = {
    params [["_reason", "manual"]];
    if (KH_over) exitWith {};
    KH_over = true;
    private _alive = { alive _x } count KH_hostiles;
    ["END", [["reason", _reason], ["hostiles_alive", _alive]]] call KH_fnc_log;
    hint format ["Kill house over: %1\nScore it with tools/killhouse_score.py", _reason];
    // Bivouac progression (arma/progression): one reward for a clean clear
    if (!isNil "PROG_fnc_missionEnd") then {
        private _ok = _reason != "died" && _alive == 0 && KH_civHits == 0;
        private _why = ["", format ["died: %1, hostiles left: %2, civilians hit: %3", _reason == "died", _alive, KH_civHits]] select !_ok;
        [["cqb"], _ok, _why] remoteExec ["PROG_fnc_missionEnd", 2];
    };
};

KH_ehHit = player addEventHandler ["Hit", {
    params ["_unit", "_source", "_damage", "_inst"];
    if (KH_over) exitWith {};
    ["HIT", [["by", typeOf _inst], ["dmg", _damage toFixed 2]] + ([_unit] call KH_fnc_xy)] call KH_fnc_log;
}];
KH_ehKilled = player addEventHandler ["Killed", {
    if (KH_over) exitWith {};
    ["DIED", [player] call KH_fnc_xy] call KH_fnc_log;
    ["died"] call KH_fnc_end;
}];
if (isClass (configFile >> "CfgPatches" >> "cba_main")) then {
    if (isNil "KH_aceEh") then {
        KH_aceEh = ["ace_unconscious", {
            params ["_unit", "_state"];
            if (_unit == player && _state && !KH_over) then {
                ["DIED", [["how", "unconscious"]] + ([player] call KH_fnc_xy)] call KH_fnc_log;
                ["died"] call KH_fnc_end;
            };
        }] call CBA_fnc_addEventHandler;
    };
};

// ------------------------------------------------------------------ calls (keys)
KH_fnc_call = {
    params ["_what"];
    if (KH_over) exitWith {};
    ["CALL", [["what", _what]] + ([player] call KH_fnc_xy)] call KH_fnc_log;
    systemChat format ["(%1)", _what];
};
if (isClass (configFile >> "CfgPatches" >> "cba_keybinding")) then {
    if (isNil "KH_keysDone") then {
        KH_keysDone = true;
        // DIK codes: G = 0x22, L = 0x26, End = 0xCF. Modifiers [shift, ctrl, alt].
        ["Kill House", "kh_glass", "Call GLASS", { ["GLASS"] call KH_fnc_call; true }, {}, [0x22, [false, true, false]]] call CBA_fnc_addKeybind;
        ["Kill House", "kh_lastman", "Call LAST MAN", { ["LASTMAN"] call KH_fnc_call; true }, {}, [0x26, [false, true, false]]] call CBA_fnc_addKeybind;
        ["Kill House", "kh_end", "End kill house run", { ["manual"] call KH_fnc_end; true }, {}, [0xCF, [false, true, false]]] call CBA_fnc_addKeybind;
    };
} else {
    KH_actions pushBack (player addAction ["<t color='#5dade2'>Call GLASS</t>", { ["GLASS"] call KH_fnc_call }, nil, 0.5, false, true]);
    KH_actions pushBack (player addAction ["Call LAST MAN", { ["LASTMAN"] call KH_fnc_call }, nil, 0.4, false, true]);
    KH_actions pushBack (player addAction ["<t color='#e74c3c'>End kill house run</t>", { ["manual"] call KH_fnc_end }, nil, 0.1, false, true]);
};

["START", [["seed", _layoutMap get "seed"], ["difficulty", _layoutMap get "difficulty"], ["par", KH_par],
           ["hostiles", count KH_hostiles], ["origin", format ["%1 %2", (KH_o select 0) toFixed 1, (KH_o select 1) toFixed 1]],
           ["dir", KH_d toFixed 1]]] call KH_fnc_log;
hint format ["Kill house ready: seed %1, difficulty %2, par %3 s.\nGo when ready.", _layoutMap get "seed", _layoutMap get "difficulty", KH_par];

// ------------------------------------------------------------------ roamers: hold until shots, then hunt
[] spawn {
    while { !KH_over } do {
        if (KH_alert) then {
            {
                if (alive _x) then { _x doMove (getPosATL player) };
            } forEach KH_roamers;
            sleep 4;
        } else {
            sleep 1;
        };
    };
};

// ------------------------------------------------------------------ tracking loop (4 Hz)
[] spawn {
    private _lastPos = -1;
    private _inDoor = -1;
    private _doorT = 0;
    private _seenRooms = [];
    private _half = KH_cell / 2;
    private _depth = 0.75;
    private _limit = 3 * KH_par;
    while { !KH_over } do {
        private _t = time - KH_t0;
        private _l = [getPosATL player] call KH_fnc_toLocal;
        _l params ["_lx", "_ly"];

        if (_t - _lastPos >= 0.5) then {
            _lastPos = _t;
            ["POS", [["x", _lx toFixed 2], ["y", _ly toFixed 2], ["dir", ((getDir player) - KH_d) toFixed 0]]] call KH_fnc_log;
        };

        // room entry
        private _key = format ["%1,%2", floor (_lx / KH_cell), floor (_ly / KH_cell)];
        private _rid = KH_cellRegion getOrDefault [_key, -1];
        if (_rid > 0 && { !(_rid in _seenRooms) }) then {
            _seenRooms pushBack _rid;
            ["ROOM", [["region", _rid], ["kind", KH_regionKind get _rid]]] call KH_fnc_log;
        };

        // doorway zones (the fatal funnel)
        private _now = -1;
        {
            private _p = _x get "pos";
            private _dx = abs (_lx - (_p select 0));
            private _dy = abs (_ly - (_p select 1));
            private _hit = if ((_x get "axis") == "x") then { _dx <= _depth && _dy <= _half } else { _dy <= _depth && _dx <= _half };
            if (_hit) exitWith { _now = _x get "id" };
        } forEach KH_doors;
        if (_now != _inDoor) then {
            if (_inDoor >= 0) then {
                ["DOOR_OUT", [["door", _inDoor], ["dur", (_t - _doorT) toFixed 2]]] call KH_fnc_log;
            };
            if (_now >= 0) then {
                _doorT = _t;
                ["DOOR_IN", [["door", _now], ["x", _lx toFixed 2], ["y", _ly toFixed 2]]] call KH_fnc_log;
            };
            _inDoor = _now;
        };

        // end conditions
        private _alive = { alive _x } count KH_hostiles;
        if (_alive == 0 && { _lx < -0.3 } && { _t > 5 }) then { ["clear"] call KH_fnc_end; };
        if (_t > _limit) then { ["timeout"] call KH_fnc_end; };
        sleep 0.25;
    };
    player removeEventHandler ["Hit", KH_ehHit];
    player removeEventHandler ["Killed", KH_ehKilled];
};
