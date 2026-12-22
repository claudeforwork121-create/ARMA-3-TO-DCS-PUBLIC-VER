/*
    camp_ops.sqf  -  the 15 mainline operations of Operation Long Haul (server). Loaded by camp_init.sqf.

    Start one from the operations board (Main or FOB box): "Start operation: <name>" shows for
    every op that's ready (territory gate met, earlier ops done). One op runs at a time.

    Each op = a site + objectives. Sites are found in this order:
      1. a marker you placed, camp_op1 ... camp_op15 (always wins)
      2. Antistasi Ultimate's zone lists (airportsX, milbases, outposts, resourcesX, factories,
         seaports, controlsX), nearest one the rebels don't own
      3. the map itself: towns, transmitters, bridges, airfields near the FOB
    Objective types:
      clear     kill or drive off the garrison in the site radius
      destroy   specific vehicles / AA / radars placed at the site
      secure    a hold-action on an intel item, radio or terminal
      rescue    free captives and walk them to the FOB (or 300 m from the site after it's clear)
      hvt       kill or cuff the officer
      hold      after the clear, hold the site against waves for some minutes
    The enemy is Antistasi's occupant faction when Antistasi runs (A3A_faction_occ), otherwise
    RHS AFRF (VDV), otherwise vanilla CSAT. Strength grows with the op number.
    Enemies spawn when a player gets within 1.5 km, to save frames.
    Finishing calls camp_fnc_completeOp (unlocks, AI CAS / ISR gating, save).
    Logs [CAMP] lines. UNTESTED IN GAME.
*/

// ------------------------------------------------------------ class pools
camp_fnc_pick = {
    // first class that exists; "kw:<words>" searches display names (side east/west/indep)
    params ["_cands", ["_kind", "AllVehicles"]];
    private _f = "";
    {
        if (_f != "") exitWith {};
        if (_x select [0, 3] == "kw:") then {
            private _kw = toLower (_x select [3]);
            { if (_f == "" && { getNumber (_x >> "scope") == 2 } && { (configName _x) isKindOf _kind }
                  && { ((toLower (getText (_x >> "displayName") + " " + configName _x)) find _kw) >= 0 }) then { _f = configName _x } } forEach ("true" configClasses (configFile >> "CfgVehicles"));
        } else { if (isClass (configFile >> "CfgVehicles" >> _x)) then { _f = _x } };
    } forEach _cands;
    _f
};

camp_fnc_factionList = {
    // Antistasi's occupant faction key -> classes (strings), else []
    params ["_key"];
    if (isNil "A3A_faction_occ") exitWith { [] };
    private _v = A3A_faction_occ getOrDefault [_key, []];
    ((flatten [_v]) select { _x isEqualType "" && { isClass (configFile >> "CfgVehicles" >> _x) } })
};

camp_fnc_infantryGroup = {
    // [classes] for one squad
    params ["_size"];
    private _fromAnti = [];
    if (!isNil "A3A_faction_occ") then {
        private _g = A3A_faction_occ getOrDefault ["groupsSquad", []];
        if (_g isNotEqualTo []) then { _fromAnti = (flatten [selectRandom _g]) select { _x isEqualType "" && { isClass (configFile >> "CfgVehicles" >> _x) } } };
    };
    if (_fromAnti isNotEqualTo []) exitWith { _fromAnti select [0, _size] };
    private _pool = [
        [["rhs_vdv_sergeant", "O_Soldier_SL_F"], "Man"] call camp_fnc_pick,
        [["rhs_vdv_machinegunner", "O_Soldier_AR_F"], "Man"] call camp_fnc_pick,
        [["rhs_vdv_LAT", "rhs_vdv_RShG2", "O_Soldier_LAT_F"], "Man"] call camp_fnc_pick,
        [["rhs_vdv_rifleman", "O_Soldier_F"], "Man"] call camp_fnc_pick,
        [["rhs_vdv_grenadier", "O_Soldier_GL_F"], "Man"] call camp_fnc_pick,
        [["rhs_vdv_medic", "O_medic_F"], "Man"] call camp_fnc_pick,
        [["rhs_vdv_marksman", "O_soldier_M_F"], "Man"] call camp_fnc_pick,
        [["rhs_vdv_rifleman", "O_Soldier_F"], "Man"] call camp_fnc_pick
    ];
    (_pool select { _x != "" }) select [0, _size]
};

camp_fnc_roleClass = {
    params ["_role"];
    private _anti = switch (_role) do {
        case "truck": { "vehiclesTrucks" }; case "ammo": { "vehiclesCargoTrucks" }; case "car": { "vehiclesLightArmed" };
        case "apc": { "vehiclesAPCs" }; case "ifv": { "vehiclesIFVs" }; case "tank": { "vehiclesTanks" };
        case "aa": { "vehiclesAA" }; case "staticaa": { "staticAA" }; case "mg": { "staticMGs" }; case "at": { "staticAT" };
        default { "" };
    };
    private _l = if (_anti == "") then { [] } else { [_anti] call camp_fnc_factionList };
    if (_l isNotEqualTo []) exitWith { selectRandom _l };
    private _c = switch (_role) do {
        case "truck": { ["rhs_gaz66_vdv", "rhs_kamaz5350_vdv", "O_Truck_02_transport_F"] };
        case "ammo": { ["rhs_gaz66_ammo_vdv", "RHS_Ural_Ammo_VDV_01", "O_Truck_02_Ammo_F"] };
        case "car": { ["rhs_tigr_sts_vdv", "rhs_uaz_dshkm_vdv", "O_MRAP_02_hmg_F"] };
        case "apc": { ["rhs_btr80a_vdv", "rhs_btr80_vdv", "O_APC_Wheeled_02_rcws_v2_F"] };
        case "ifv": { ["rhs_bmd2m", "rhs_bmp2_vdv", "O_APC_Tracked_02_cannon_F"] };
        case "tank": { ["rhs_t72ba_tv", "rhs_t80bv", "O_MBT_02_cannon_F"] };
        case "aa": { ["rhs_zsu234_aa", "RHS_Ural_Zu23_VDV_01", "O_APC_Tracked_02_AA_F"] };
        case "staticaa": { ["rhs_Igla_AA_pod_vdv", "RHS_ZU23_VDV", "O_static_AA_F"] };
        case "mg": { ["rhs_KORD_high_VDV", "RHS_NSV_TriPod_VDV", "O_HMG_01_high_F"] };
        case "at": { ["rhs_Kornet_9M133_2_vdv", "rhs_SPG9M_VDV", "O_static_AT_F"] };
        case "radar": { ["kw:p-37", "kw:radar", "Land_TTowerBig_2_F"] };
        case "officer": { ["rhs_vdv_officer", "rhs_vdv_officer_armored", "O_officer_F"] };
        case "captive": { ["kw:partisan", "rhsgref_nat_rifleman", "I_G_Soldier_F", "C_man_1"] };
        case "intel": { ["Land_Laptop_unfolded_F", "Land_SatellitePhone_F"] };
        case "radio": { ["Land_DataTerminal_01_F", "Land_SatellitePhone_F", "Land_Laptop_unfolded_F"] };
        default { [] };
    };
    [_c] call camp_fnc_pick
};

// ------------------------------------------------------------ operations
// id, site kind, radius, objectives  (counts scale up with the op number)
camp_opDefs = [
    ["op1",  "fob",       250, [["clear", 2]]],
    ["op2",  "road",      300, [["clear", 2], ["destroy", ["truck", "truck", "ammo"]]]],
    ["op3",  "relay",     300, [["clear", 3], ["secure", "radio"]]],
    ["op4",  "depot",     350, [["clear", 3], ["destroy", ["ammo", "ammo", "truck"]], ["secure", "intel"]]],
    ["op5",  "village",   300, [["clear", 3], ["rescue", 4]]],
    ["op6",  "crossing",  300, [["clear", 3], ["hold", 10]]],
    ["op7",  "airfield",  600, [["clear", 4], ["destroy", ["aa", "staticaa"]]]],
    ["op8",  "samnet",   3500, [["destroy", ["aa", "aa", "staticaa", "radar"]]]],
    ["op9",  "ew",        350, [["clear", 4], ["secure", "radio"], ["destroy", ["radar"]]]],
    ["op10", "town",      500, [["clear", 5], ["destroy", ["apc", "ifv", "tank"]]]],
    ["op11", "airbase",   800, [["clear", 6], ["destroy", ["aa", "aa", "staticaa"]]]],
    ["op12", "adbelt",   4500, [["destroy", ["aa", "aa", "aa", "staticaa", "staticaa", "radar", "radar"]]]],
    ["op13", "parts",    5000, [["secure", "intel"], ["secure", "intel"], ["secure", "intel"]]],
    ["op14", "compound",  250, [["clear", 4], ["hvt", 1]]],
    ["op15", "hq",        700, [["clear", 8], ["destroy", ["tank", "ifv", "aa"]], ["hvt", 1]]]
];

camp_fnc_opDef = { params ["_id"]; (camp_opDefs select { (_x select 0) == _id }) param [0, []] };

camp_fnc_findSite = {
    // -> position, or [] if nothing fits
    params ["_id", "_kind"];
    private _m = "camp_" + _id;
    if (getMarkerType _m != "" || { (getMarkerPos _m) distance2D [0,0] > 1 }) exitWith { getMarkerPos _m };
    private _fob = call camp_fnc_fob;
    if (_fob isEqualTo []) then { _fob = [worldSize / 2, worldSize / 2, 0] };
    if (_kind == "fob") exitWith { _fob };
    private _notOurs = {
        params ["_list"];
        private _l = _list select { isNil "sidesX" || { (sidesX getVariable [_x, sideUnknown]) != (call camp_fnc_side) } };
        _l = _l apply { getMarkerPos _x };
        [_l, [], { _x distance2D _fob }, "ASCEND"] call BIS_fnc_sortBy
    };
    private _anti = if (isNil "airportsX") then { [] } else {
        switch (_kind) do {
            case "road": { [controlsX] call _notOurs };
            case "relay"; case "ew": { [outposts] call _notOurs };
            case "depot": { [resourcesX + factories] call _notOurs };
            case "crossing": { [outposts + controlsX] call _notOurs };
            case "airfield": { [airportsX] call _notOurs };
            case "airbase": { private _a = [airportsX] call _notOurs; if (_a isEqualTo []) then { [] } else { [_a select (count _a - 1)] } };
            case "hq": { [milbases] call _notOurs };
            case "compound"; case "town"; case "village": { [] };
            default { [] };
        }
    };
    if (_anti isNotEqualTo []) exitWith { _anti select 0 };
    // map fallback
    private _near = {
        params ["_types", ["_min", 1500], ["_max", 9000]];
        private _l = (nearestLocations [_fob, _types, _max]) select { (locationPosition _x) distance2D _fob > _min };
        if (_l isEqualTo []) then { [] } else { locationPosition (_l select 0) }
    };
    private _p = switch (_kind) do {
        case "road": { private _r = (_fob getPos [2500, random 360]) nearRoads 800; if (_r isEqualTo []) then { [] } else { getPosATL (selectRandom _r) } };
        case "relay"; case "ew": {
            private _t = (nearestTerrainObjects [_fob, ["TRANSMITTER"], 9000]) select { _x distance2D _fob > 1500 };
            if (_t isEqualTo []) then { [["Hill"]] call _near } else { getPosATL (_t select 0) }
        };
        case "depot": { [["NameVillage", "NameLocal"], 1500] call _near };
        case "village"; case "compound": { [["NameVillage"], 2000] call _near };
        case "town": { [["NameCity", "NameCityCapital"], 3000, 15000] call _near };
        case "crossing": {
            private _b = (nearestTerrainObjects [_fob, ["BRIDGE"], 9000]) select { _x distance2D _fob > 1500 };
            if (_b isEqualTo []) then { [["NameVillage"], 2000] call _near } else { getPosATL (_b select 0) }
        };
        case "airfield"; case "airbase": { [["Airport"], 2000, 25000] call _near };
        case "hq": { [["NameCityCapital", "NameCity"], 5000, 25000] call _near };
        case "samnet"; case "adbelt"; case "parts": { _fob getPos [6000 + random 3000, random 360] };
        default { [] };
    };
    if (_p isEqualTo []) then { _fob getPos [3000, random 360] } else { _p }
};

// ------------------------------------------------------------ spawning
camp_fnc_spawnInf = {
    params ["_pos", "_size", ["_patrol", true]];
    if (!isNil "camp_fnc_enemyMult") then { _size = round (_size * ([_pos] call camp_fnc_enemyMult)) };   // difficulty, hot areas
    private _cls = [_size] call camp_fnc_infantryGroup;
    if (_cls isEqualTo []) exitWith { grpNull };
    private _g = createGroup [call camp_fnc_enemySide, true];
    { _g createUnit [_x, _pos, [], 20, "FORM"] } forEach _cls;
    if (_patrol) then { [_g, _pos, 150] call BIS_fnc_taskPatrol } else { [_g, _pos] call BIS_fnc_taskDefend };
    camp_opUnits append units _g;
    _g
};

camp_fnc_spawnVeh = {
    params ["_role", "_pos"];
    private _cls = [_role] call camp_fnc_roleClass;
    if (_cls == "") exitWith { ["NO_CLASS", [["role", _role]]] call camp_fnc_log; objNull };
    private _p = _pos findEmptyPosition [5, 120, _cls];
    if (_p isEqualTo []) then { _p = _pos getPos [20 + random 60, random 360] };
    private _v = createVehicle [_cls, _p, [], 0, "NONE"];
    _v setDir random 360;
    if (_role in ["radar", "intel", "radio"]) exitWith { camp_opObjects pushBack _v; _v };
    if (!(_cls isKindOf "Man")) then {
        (call camp_fnc_enemySide) createVehicleCrew _v;
        camp_opUnits append crew _v;
    };
    camp_opObjects pushBack _v;
    _v
};

// ------------------------------------------------------------ running an op
if (isNil "camp_activeOp") then { camp_activeOp = "" };

camp_fnc_startOp = {
    params ["_id"];
    if (camp_activeOp != "") exitWith { format ["Operation already running: %1.", camp_activeOp] remoteExec ["hint", remoteExecutedOwner] };
    if (camp_state getOrDefault ["over", false]) exitWith { "Iron Man: the campaign is over." remoteExec ["hint", remoteExecutedOwner] };
    private _row = (camp_cfg get "ops") select { (_x select 0) == _id };
    if (_row isEqualTo []) exitWith {};
    (_row select 0) params ["", "_name", "_gate"];
    if (_id in (camp_state get "ops")) exitWith {};
    private _held = call camp_fnc_held;
    if (_held < _gate) exitWith { format ["%1 needs %2%% of the map held (now %3%%).", _name, _gate, _held] remoteExec ["hint", remoteExecutedOwner] };
    ([_id] call camp_fnc_opDef) params ["", "_kind", "_rad", "_objs"];
    private _pos = [_id, _kind] call camp_fnc_findSite;
    camp_activeOp = _id; publicVariable "camp_activeOp";
    camp_opUnits = []; camp_opObjects = []; camp_opState = createHashMap;
    camp_opState set ["pos", _pos]; camp_opState set ["rad", _rad]; camp_opState set ["spawned", false];
    camp_opState set ["objs", _objs apply { [_x select 0, _x select 1, false, []] }];   // type, arg, done, things
    private _mk = createMarker ["camp_op_area", _pos];
    _mk setMarkerShapeLocal "ELLIPSE"; _mk setMarkerSizeLocal [_rad, _rad]; _mk setMarkerColorLocal "ColorOPFOR"; _mk setMarkerBrush "FDiagonal";
    camp_taskN = (missionNamespace getVariable ["camp_taskN", 0]) + 1;   // a task of its own: the last op's late cleanup can't delete this one
    private _tid = format ["camp_task_%1", camp_taskN];
    camp_opState set ["task", _tid];
    [call camp_fnc_side, _tid, [format ["%1. Objectives: %2.", _name, (_objs apply { _x select 0 }) joinString ", "], _name, ""], _pos, "ASSIGNED", 1, true, "attack"] call BIS_fnc_taskCreate;
    ["OP_START", [["id", _id], ["site", _kind], ["x", (_pos select 0) toFixed 0], ["y", (_pos select 1) toFixed 0]]] call camp_fnc_log;
    [] spawn camp_fnc_opLoop;
};

camp_fnc_opSpawn = {
    // fills the site once a player is close
    private _id = camp_activeOp;
    private _pos = camp_opState get "pos";
    private _rad = camp_opState get "rad";
    private _n = parseNumber (_id select [2]);
    private _sq = 6 + floor (_n / 3);           // squad size grows with the op number
    private _objs = camp_opState get "objs";
    {
        _x params ["_type", "_arg"];
        switch (_type) do {
            case "clear": {
                // main operations dig in while they wait (camp_board.sqf): +1 squad and +1 MG position per level
                private _dig = if ((_id select [0, 4]) != "job:" && { !isNil "camp_fnc_digLevel" }) then { [_id] call camp_fnc_digLevel } else { 0 };
                _arg = _arg + _dig;
                for "_i" from 1 to _dig do { ["mg", _pos getPos [random (_rad * 0.5), random 360]] call camp_fnc_spawnVeh };
                if (_dig > 0) then { ["DIG_IN", [["id", _id], ["level", _dig]]] call camp_fnc_log };
                for "_i" from 1 to _arg do { [_pos getPos [random (_rad * 0.6), random 360], _sq, _i % 2 == 0] call camp_fnc_spawnInf };
                if (_n >= 4) then { for "_i" from 1 to (floor (_n / 4)) do { ["mg", _pos getPos [random (_rad * 0.5), random 360]] call camp_fnc_spawnVeh } };
                if (_n >= 7) then { ["car", _pos getPos [random (_rad * 0.5), random 360]] call camp_fnc_spawnVeh };
            };
            case "destroy": {
                private _things = [];
                private _spread = if (_rad > 1000) then { _rad } else { _rad * 0.6 };
                {
                    private _p = if (_rad > 1000) then { _pos getPos [600 + random _spread, random 360] } else { _pos getPos [random _spread, random 360] };
                    private _v = [_x, _p] call camp_fnc_spawnVeh;
                    if (!isNull _v) then {
                        _things pushBack _v;
                        // spread-out sites get a guard squad each
                        if (_rad > 1000) then { [_p, 4, false] call camp_fnc_spawnInf };
                    };
                } forEach _arg;
                _x set [3, _things];
            };
            case "secure": {
                private _p = if (_rad > 1000) then { _pos getPos [800 + random _rad, random 360] } else { _pos getPos [random (_rad * 0.4), random 360] };
                private _o = [_arg, _p] call camp_fnc_spawnVeh;
                if (_rad > 1000) then { [_p, 5, false] call camp_fnc_spawnInf };
                _x set [3, [_o]];
                [_o, _forEachIndex] remoteExec ["camp_fnc_addSecureAction", 0, _o];
            };
            case "rescue": {
                private _things = [];
                for "_i" from 1 to _arg do {
                    private _cls = ["captive"] call camp_fnc_roleClass;
                    private _g = createGroup [civilian, true];
                    private _u = _g createUnit [_cls, _pos getPos [random (_rad * 0.4), random 360], [], 5, "NONE"];
                    removeAllWeapons _u; _u setCaptive true; _u disableAI "MOVE";
                    _u switchMove "Acts_AidlPsitMstpSsurWnonDnon_loop";
                    _things pushBack _u;
                    [_u] remoteExec ["camp_fnc_addFreeAction", 0, _u];
                };
                _x set [3, _things];
            };
            case "observe": {
                // something worth watching, and its guards
                [_pos, 5, true] call camp_fnc_spawnInf;
                ["truck", _pos getPos [random 60, random 360]] call camp_fnc_spawnVeh;
            };
            case "convoy": {
                // 2-3 vehicles drive from the job position to the destination by road
                private _dest = _arg;
                private _things = [];
                private _road = [_pos, 300] call BIS_fnc_nearestRoad;
                private _start = if (isNull _road) then { _pos } else { getPosATL _road };
                private _g = createGroup [call camp_fnc_enemySide, true];
                {
                    private _v = [_x, _start getPos [_forEachIndex * 25, 0]] call camp_fnc_spawnVeh;
                    if (!isNull _v) then {
                        _things pushBack _v;
                        (crew _v) joinSilent _g;
                    };
                } forEach (["truck", "car", "truck"] select [0, 2 + floor random 2]);
                _g setBehaviour "SAFE"; _g setSpeedMode "LIMITED"; _g setFormation "COLUMN";
                private _wp = _g addWaypoint [_dest, 50]; _wp setWaypointType "MOVE";
                _x set [3, _things];
                camp_opState set ["convoy_dest", _dest];
            };
            case "pilot": {
                // the pilot hides near the wreck; their search team is close
                private _wreck = createVehicle [["Land_Wreck_Heli_Attack_01_F", "Land_Wreck_Plane_Transport_01_F"] select (random 1 < 0.3), _pos, [], 0, "NONE"];
                camp_opObjects pushBack _wreck;
                private _g = createGroup [call camp_fnc_side, true];
                private _hide = _pos getPos [150 + random 200, random 360];
                private _u = _g createUnit [["kw:pilot|B_Pilot_F"] call camp_fnc_findVeh, _hide, [], 30, "NONE"];
                if (isNull _u) then { _u = _g createUnit ["B_Pilot_F", _hide, [], 30, "NONE"] };
                removeAllWeapons _u; _u setUnitPos "DOWN"; _u disableAI "MOVE"; _u setCaptive true;
                [_u] remoteExec ["camp_fnc_addFreeAction", 0, _u];
                private _s = [_pos getPos [500, random 360], 6, true] call camp_fnc_spawnInf;
                if (!isNull _s) then { private _wp = _s addWaypoint [_hide, 120]; _wp setWaypointType "SAD" };
                _x set [3, [_u]];
            };
            case "hvt": {
                private _g = createGroup [call camp_fnc_enemySide, true];
                private _u = _g createUnit [["officer"] call camp_fnc_roleClass, _pos getPos [random (_rad * 0.3), random 360], [], 5, "NONE"];
                [_g, getPosATL _u] call BIS_fnc_taskDefend;
                [getPosATL _u, 4, false] call camp_fnc_spawnInf;   // bodyguards
                camp_opUnits pushBack _u;
                _x set [3, [_u]];
            };
        };
    } forEach _objs;
    camp_opState set ["spawned", true];
    ["OP_SPAWNED", [["id", _id], ["units", count camp_opUnits], ["objects", count camp_opObjects]]] call camp_fnc_log;
};

camp_fnc_addSecureAction = {
    params ["_o", "_idx"];
    if (!hasInterface || { isNull _o }) exitWith {};
    [_o, "Secure", "\a3\ui_f\data\IGUI\Cfg\holdactions\holdAction_search_ca.paa", "\a3\ui_f\data\IGUI\Cfg\holdactions\holdAction_search_ca.paa",
     "_this distance _target < 3", "_caller distance _target < 3", {}, {}, { params ["_t", "", "", "_a"]; [_a select 0] remoteExec ["camp_fnc_secured", 2] }, {}, [_idx], 6, 10, true] call BIS_fnc_holdActionAdd;
};
camp_fnc_secured = {
    params ["_idx"];
    private _o = (camp_opState get "objs") select _idx;
    _o set [2, true];
    ["SECURED", [["idx", _idx]]] call camp_fnc_log;
    "Secured." remoteExec ["hint", 0];
};

camp_fnc_addFreeAction = {
    params ["_u"];
    if (!hasInterface || { isNull _u }) exitWith {};
    _u addAction ["<t color='#9fe870'>Free and bring along</t>", {
        params ["_u", "_caller"];
        [_u, _caller] remoteExec ["camp_fnc_freed", 2];
    }, nil, 6, true, true, "", "!(_target getVariable ['camp_freed', false])", 3];
};
camp_fnc_freed = {
    params ["_u", "_caller"];
    _u setVariable ["camp_freed", true, true];
    _u enableAI "MOVE"; _u setCaptive false;
    [_u, ""] remoteExec ["switchMove", 0];
    [_u] joinSilent group _caller;
};

camp_fnc_objDone = {
    // checks one objective, returns true when done
    params ["_o"];
    _o params ["_type", "_arg", "_done", "_things"];
    if (_done) exitWith { true };
    private _pos = camp_opState get "pos";
    private _rad = camp_opState get "rad";
    switch (_type) do {
        case "clear": {
            private _left = { alive _x && { _x distance2D _pos < _rad * 1.2 } && { !(captive _x) } && { lifeState _x != "INCAPACITATED" } } count camp_opUnits;
            private _start = camp_opState getOrDefault ["clear_start", count camp_opUnits];
            camp_opState set ["clear_start", _start];
            _left <= (2 max floor (_start * 0.1))       // the last few stragglers don't block it
        };
        case "destroy": { (_things findIf { alive _x && { damage _x < 0.9 } && { canMove _x || { _x isKindOf "StaticWeapon" } || { _x isKindOf "Static" } } }) < 0 };
        case "secure": { false };      // set by camp_fnc_secured
        case "rescue": {
            private _fob = call camp_fnc_fob;
            private _cleared = camp_opState getOrDefault ["cleared", false];
            (_things findIf { alive _x && { !(_x getVariable ["camp_freed", false]) || { (_x distance2D _fob > 200) && { !_cleared || { _x distance2D _pos < 300 } } } } }) < 0
            && { (_things findIf { alive _x }) >= 0 }
        };
        case "hvt": { (_things findIf { alive _x && { !(_x getVariable ["ace_captives_isHandcuffed", false]) } }) < 0 };
        case "observe": {
            // a player within 700 m with a clear line of sight to the site, for _arg seconds in total
            private _seen = allPlayers findIf { _x distance2D _pos < 700 && { !(terrainIntersectASL [eyePos _x, AGLToASL (_pos vectorAdd [0, 0, 2])]) } } >= 0;
            if (_seen) then { camp_opState set ["observed", (camp_opState getOrDefault ["observed", 0]) + 5] };
            (camp_opState getOrDefault ["observed", 0]) >= _arg
        };
        case "convoy": {
            private _dest = camp_opState getOrDefault ["convoy_dest", _pos];
            if ((_things findIf { alive _x && { canMove _x } && { _x distance2D _dest < 150 } }) >= 0) then { camp_opState set ["failed", "The convoy got through."] };
            (_things findIf { alive _x && { canMove _x } }) < 0
        };
        case "pilot": {
            private _fob = call camp_fnc_fob;
            (_things findIf { alive _x && { (_x getVariable ["camp_freed", false]) } && { _fob isNotEqualTo [] } && { _x distance2D _fob < 200 } }) >= 0
            || { (_things findIf { alive _x }) < 0 && { camp_opState set ["failed", "The pilot is dead."]; false } }
        };
        case "hold": {
            if !(camp_opState getOrDefault ["cleared", false]) exitWith { false };
            private _t0 = camp_opState getOrDefault ["hold_t0", -1];
            if (_t0 < 0) then {
                camp_opState set ["hold_t0", time];
                format ["Hold the site for %1 minutes. Counterattack incoming.", _arg] remoteExec ["hint", 0];
                [_arg] spawn camp_fnc_waves;
                false
            } else { time - _t0 > _arg * 60 }
        };
        default { true };
    }
};

camp_fnc_waves = {
    params ["_min"];
    private _pos = camp_opState get "pos";
    private _n = parseNumber (camp_activeOp select [2]);
    for "_w" from 1 to (_min / 3) do {
        if (camp_activeOp == "") exitWith {};
        private _from = _pos getPos [1200, random 360];
        private _g = [_from, 6 + _w, true] call camp_fnc_spawnInf;
        { deleteWaypoint _x } forEachReversed waypoints _g;
        private _wp = _g addWaypoint [_pos, 50]; _wp setWaypointType "SAD";
        if (_w >= 2 && { _n >= 6 }) then { private _v = ["apc", _from getPos [50, 0]] call camp_fnc_spawnVeh; if (!isNull _v) then { (group driver _v) addWaypoint [_pos, 80] } };
        ["WAVE", [["n", _w]]] call camp_fnc_log;
        sleep 180;
    };
};

camp_fnc_opLoop = {
    private _id = camp_activeOp;
    private _pos = camp_opState get "pos";
    while { camp_activeOp == _id } do {
        sleep 5;
        if !(camp_opState get "spawned") then {
            if ((allPlayers findIf { _x distance2D _pos < 1500 + (camp_opState get "rad") }) >= 0) then { call camp_fnc_opSpawn };
            continue;
        };
        private _objs = camp_opState get "objs";
        {
            if (!(_x select 2) && { [_x] call camp_fnc_objDone }) then {
                _x set [2, true];
                if ((_x select 0) == "clear") then { camp_opState set ["cleared", true] };
                ["OBJ_DONE", [["id", _id], ["type", _x select 0]]] call camp_fnc_log;
                format ["Objective complete: %1 (%2 of %3)", _x select 0, { _x select 2 } count _objs, count _objs] remoteExec ["hint", 0];
            };
        } forEach _objs;
        private _failed = camp_opState getOrDefault ["failed", ""];
        if (_failed isNotEqualTo "") exitWith {
            [camp_opState getOrDefault ["task", "camp_task"], "FAILED"] call BIS_fnc_taskSetState;
            format ["Failed: %1", _failed] remoteExec ["hint", 0];
            ["OP_FAILED", [["id", _id], ["why", _failed]]] call camp_fnc_log;
            if ((_id select [0, 4]) == "job:") then {
                private _b = camp_state getOrDefault ["board", []];
                private _i = _b findIf { (_x select 0) == _id };
                if (_i >= 0) then { _b deleteAt _i; call camp_fnc_save };
            };
            [] spawn camp_fnc_opCleanup;
        };
        if ((_objs findIf { !(_x select 2) }) < 0) exitWith {
            [camp_opState getOrDefault ["task", "camp_task"], "SUCCEEDED"] call BIS_fnc_taskSetState;
            if ((_id select [0, 4]) == "job:") then { [_id] call camp_fnc_completeJob } else { [_id, true] call camp_fnc_completeOp };
            [] spawn camp_fnc_opCleanup;
        };
    };
};

camp_fnc_abortOp = {
    if (camp_activeOp == "") exitWith {};
    ["OP_ABORT", [["id", camp_activeOp]]] call camp_fnc_log;
    [camp_opState getOrDefault ["task", "camp_task"], "CANCELED"] call BIS_fnc_taskSetState;
    [] spawn camp_fnc_opCleanup;
};

camp_fnc_opCleanup = {
    private _units = +camp_opUnits; private _objs = +camp_opObjects;
    private _tid = camp_opState getOrDefault ["task", "camp_task"];   // this op's task, read before a new op replaces camp_opState
    camp_activeOp = ""; publicVariable "camp_activeOp";
    deleteMarker "camp_op_area";
    sleep 600;
    // only what no player can see
    { private _o = _x; if (!isNull _o && { (allPlayers findIf { _x distance2D _o < 800 }) < 0 }) then { deleteVehicle _o } } forEach (_units + _objs);
    [_tid] call BIS_fnc_deleteTask;
};
