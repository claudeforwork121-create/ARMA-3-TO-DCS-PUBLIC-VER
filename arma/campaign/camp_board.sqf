/*
    Job board at the FOB: 6 to 8 side jobs built from what the enemy is doing.  (design notes, 19 Dec 2026)

    Jobs come from the enemy's real positions when Antistasi is running (its zone lists: controlsX roadblocks,
    airportsX, milbases, outposts, resourcesX, owned by Occupants in sidesX) and from what the enemy is doing
    right now (areas on alert after the evidence or civilian systems raised them). Without Antistasi they fall
    back to the same site finder the operations use.

      recon       watch a site for a while from cover            reward: intel (the next job board shows more)
      convoy      stop a convoy driving between two enemy sites   reward: ammo and explosives
      pilot       find a downed pilot before their search team    reward: medical, a radio
      radar       knock out a radar and its air defense           reward: launcher ammo; the AI pilot's next sortie is safer
      cache       destroy a weapons cache                         reward: weapons from the cache
      checkpoint  take down a roadblock                           reward: a vehicle at the FOB
      search      ambush a search party hunting you               reward: the area calms down

    A job not taken expires after 8 to 24 in-game hours. Missing one only costs its loot, never the story.
    Main operations never expire, but every 2 in-game days one waits, it digs in: one more squad and one
    more machine-gun position (up to +4).

    One job or operation at a time (they share the op engine in camp_ops.sqf).
*/

camp_boardCfg = createHashMapFromArray [
    ["size_min", 6], ["size_max", 8],
    ["refresh_s", 600],
    ["expire_h", [8, 24]],
    ["dig_days", 2], ["dig_max", 4],
    // reward items are added to the FOB pool; kw: lists are searched in CfgWeapons/CfgMagazines (first hit wins)
    ["rewards", createHashMapFromArray [
        ["recon",      ["ACE_Vector", "kw:rangefinder|Rangefinder"]],
        ["convoy",     ["DemoCharge_Remote_Mag", "SatchelCharge_Remote_Mag", "kw:m855a1|30Rnd_556x45_Stanag", "kw:m67|HandGrenade"]],
        ["pilot",      ["ACE_fieldDressing", "ACE_packingBandage", "ACE_tourniquet", "ACE_splint", "ACE_morphine", "ACE_epinephrine", "kw:prc-152|kw:prc152"]],
        ["radar",      ["kw:smaw_hedp|kw:maaws_heat|kw:m136|NLAW_F"]],
        ["cache",      ["kw:rhs_weap_pkp|kw:rhs_weap_ak74m|arifle_AKM_F", "kw:rhs_100rnd_762x54mmr|kw:rhs_30rnd_545x39"]],
        ["checkpoint", ["veh"]],
        ["search",     ["kw:smokeshellgreen|SmokeShellGreen"]]
    ]]
];

// ------------------------------------------------------------ time
camp_fnc_hoursNow = { ((date select 0) + dateToNumber date) * 8760 };    // in-game hours, absolute

camp_fnc_digLevel = {
    // how dug in a main operation is: every dig_days in-game days since it became available
    params ["_id"];
    private _av = camp_state getOrDefault ["avail", createHashMap];
    if !(_id in _av) then { _av set [_id, call camp_fnc_hoursNow]; camp_state set ["avail", _av] };
    private _days = ((call camp_fnc_hoursNow) - (_av get _id)) / 24;
    (floor (_days / (camp_boardCfg get "dig_days"))) min (camp_boardCfg get "dig_max") max 0
};

// ------------------------------------------------------------ where the enemy is and what it's doing
camp_fnc_enemyZones = {
    // [[pos, kind, name], ...] of enemy-held Antistasi zones; [] without Antistasi
    if (isNil "sidesX") exitWith { [] };
    private _foe = call camp_fnc_enemySide;
    private _out = [];
    {
        _x params ["_list", "_kind"];
        if (!isNil _list) then {
            {
                if ((sidesX getVariable [_x, sideUnknown]) == _foe) then {
                    private _loc = nearestLocations [getMarkerPos _x, ["NameVillage", "NameCity", "NameCityCapital", "NameLocal"], 3000];
                    _out pushBack [getMarkerPos _x, _kind, if (_loc isEqualTo []) then { _kind } else { text (_loc select 0) }];
                };
            } forEach (missionNamespace getVariable [_list, []]);
        };
    } forEach [["controlsX", "roadblock"], ["airportsX", "airfield"], ["milbases", "base"], ["outposts", "outpost"], ["resourcesX", "resource"], ["seaports", "port"]];
    _out
};

camp_fnc_jobSite = {
    // picks where a job happens and says why: [pos, reason] or [] if nowhere fits
    params ["_type"];
    private _fob = call camp_fnc_fob;
    private _zones = (call camp_fnc_enemyZones) select { _fob isEqualTo [] || { (_x select 0) distance2D _fob > 1500 } };
    private _pick = { params ["_kinds"]; private _c = _zones select { (_x select 1) in _kinds }; if (_c isEqualTo []) then { [] } else { selectRandom _c } };
    switch (_type) do {
        case "recon": {
            private _z = [["base", "airfield", "outpost"]] call _pick;
            if (_z isEqualTo []) exitWith { [] };
            [_z select 0, format ["Movement at the %1 near %2. Find out what they're doing: watch it for two minutes.", _z select 1, _z select 2]]
        };
        case "convoy": {
            private _a = [["base", "airfield", "outpost", "resource"]] call _pick;
            if (_a isEqualTo []) exitWith { [] };
            private _bs = _zones select { private _d = (_x select 0) distance2D (_a select 0); _d > 2000 && { _d < 7000 } };
            if (_bs isEqualTo []) exitWith { [] };
            private _b = selectRandom _bs;
            [[_a select 0, _b select 0], format ["A supply convoy is running from %1 to %2. Stop it before it gets there.", _a select 2, _b select 2]]
        };
        case "pilot": {
            private _z = [["airfield", "base"]] call _pick;
            private _c = if (_z isEqualTo []) then { if (_fob isEqualTo []) then { [] } else { _fob getPos [3000 + random 4000, random 360] } } else { (_z select 0) getPos [2500 + random 2500, random 360] };
            if (_c isEqualTo [] || { surfaceIsWater _c }) exitWith { [] };
            [_c, "A friendly pilot went down. Their search team is already out. Get there first."]
        };
        case "radar": {
            private _z = [["airfield", "base"]] call _pick;
            if (_z isEqualTo []) exitWith { [] };
            [(_z select 0) getPos [400 + random 600, random 360], format ["A radar near %1 is watching the valley for our air. Knock it out.", _z select 2]]
        };
        case "cache": {
            private _z = [["outpost", "resource", "roadblock"]] call _pick;
            if (_z isEqualTo []) exitWith { [] };
            [(_z select 0) getPos [300 + random 500, random 360], format ["Locals report a weapons cache outside %1.", _z select 2]]
        };
        case "checkpoint": {
            private _z = [["roadblock"]] call _pick;
            if (_z isEqualTo []) exitWith { [] };
            [_z select 0, format ["The roadblock at %1 is choking our routes. Take it down.", _z select 2]]
        };
        case "search": {
            private _a = (missionNamespace getVariable ["camp_alertAreas", []]) select { (_x select 1) >= 2 };
            if (_a isEqualTo []) exitWith { [] };
            private _s = selectRandom _a;
            [_s select 0, "They're searching for us after the last job. Ambush the search party before they find something."]
        };
        default { [] };
    }
};

camp_fnc_jobObjectives = {
    params ["_type", "_where"];
    switch (_type) do {
        case "recon":      { [["observe", 120]] };
        case "convoy":     { [["convoy", _where select 1]] };
        case "pilot":      { [["pilot", 1]] };
        case "radar":      { [["clear", 1], ["destroy", ["radar", "staticaa"]]] };
        case "cache":      { [["clear", 1], ["destroy", ["ammo", "ammo"]]] };
        case "checkpoint": { [["clear", 2], ["destroy", ["mg"]]] };
        case "search":     { [["clear", 2]] };
        default { [["clear", 1]] };
    }
};

camp_jobNames = createHashMapFromArray [
    ["recon", "Recon"], ["convoy", "Convoy ambush"], ["pilot", "Downed pilot"], ["radar", "Radar strike"],
    ["cache", "Weapons cache"], ["checkpoint", "Roadblock takedown"], ["search", "Hunt the hunters"]
];

// ------------------------------------------------------------ the board (server)
camp_fnc_boardRefresh = {
    // drop expired jobs, fill up to 6-8 with new ones; spreads job types
    if (!isServer) exitWith {};
    private _now = call camp_fnc_hoursNow;
    private _board = (camp_state getOrDefault ["board", []]) select { (_x select 5) > _now || { (_x select 0) == camp_activeOp } };
    private _want = (camp_boardCfg get "size_min") + floor random ((camp_boardCfg get "size_max") - (camp_boardCfg get "size_min") + 1);
    private _types = ["recon", "convoy", "pilot", "radar", "cache", "checkpoint", "search"];
    private _tries = 0;
    while { count _board < _want && { _tries < 40 } } do {
        _tries = _tries + 1;
        // prefer types the board doesn't have yet
        private _have = _board apply { _x select 1 };
        private _fresh = _types select { !(_x in _have) };
        private _type = selectRandom ([_types, _fresh] select (_fresh isNotEqualTo []));
        private _site = [_type] call camp_fnc_jobSite;
        if (_site isEqualTo []) then { continue };
        _site params ["_where", "_why"];
        private _pos = if (_type == "convoy") then { _where select 0 } else { _where };
        if ((_board findIf { ((_x select 4) distance2D _pos) < 800 }) >= 0) then { continue };
        private _n = (camp_state getOrDefault ["job_n", 0]) + 1;
        camp_state set ["job_n", _n];
        (camp_boardCfg get "expire_h") params ["_e0", "_e1"];
        _board pushBack [format ["job:%1", _n], _type, camp_jobNames get _type, _why, _pos, _now + _e0 + random (_e1 - _e0), [_type, _where] call camp_fnc_jobObjectives];
    };
    camp_state set ["board", _board];
    call camp_fnc_save;
};

camp_fnc_boardAdvance = {
    // after a rest: expire what timed out and refill; dig-in follows from the clock on its own
    params [["_days", 0.5]];
    call camp_fnc_boardRefresh;
    ["BOARD", [["after_rest_days", _days], ["jobs", count (camp_state get "board")]]] call camp_fnc_log;
};

camp_fnc_boardText = {
    private _now = call camp_fnc_hoursNow;
    private _L = ["<t size='1.2'>JOB BOARD</t>"];
    {
        _x params ["_id", "_type", "_name", "_why", "_pos", "_exp"];
        _L pushBack format ["<t color='#ffd27f'>%1. %2</t> (grid %3, %4 h left)<br/><t size='0.85'>%5</t>",
            _forEachIndex + 1, _name, mapGridPosition _pos, round ((_exp - _now) max 0), _why];
    } forEach (camp_state getOrDefault ["board", []]);
    if ((camp_state getOrDefault ["board", []]) isEqualTo []) then { _L pushBack "Nothing right now. Check back later." };
    _L joinString "<br/>"
};

camp_fnc_startJob = {
    // server; remoteExec from the board action
    params ["_jobId"];
    if (camp_activeOp != "") exitWith { format ["Busy: %1 is running.", camp_activeOp] remoteExec ["hint", remoteExecutedOwner] };
    if (camp_state getOrDefault ["over", false]) exitWith {};
    private _j = (camp_state getOrDefault ["board", []]) select { (_x select 0) == _jobId };
    if (_j isEqualTo []) exitWith { "That job is gone." remoteExec ["hint", remoteExecutedOwner] };
    (_j select 0) params ["_id", "_type", "_name", "_why", "_pos", "", "_objs"];
    camp_activeOp = _id; publicVariable "camp_activeOp";
    camp_opUnits = []; camp_opObjects = []; camp_opState = createHashMap;
    camp_opState set ["pos", _pos]; camp_opState set ["rad", [300, 250] select (_type in ["checkpoint", "search"])]; camp_opState set ["spawned", false];
    camp_opState set ["job", _type];
    camp_opState set ["objs", _objs apply { [_x select 0, _x select 1, false, []] }];
    private _mk = createMarker ["camp_op_area", _pos];
    _mk setMarkerShapeLocal "ELLIPSE"; _mk setMarkerSizeLocal [300, 300]; _mk setMarkerColorLocal "ColorOrange"; _mk setMarkerBrush "Border";
    camp_taskN = (missionNamespace getVariable ["camp_taskN", 0]) + 1;   // a task of its own: the last op's late cleanup can't delete this one
    private _tid = format ["camp_task_%1", camp_taskN];
    camp_opState set ["task", _tid];
    [call camp_fnc_side, _tid, [_why, _name, ""], _pos, "ASSIGNED", 1, true, "search"] call BIS_fnc_taskCreate;
    ["JOB_START", [["id", _id], ["type", _type]]] call camp_fnc_log;
    [] spawn camp_fnc_opLoop;
};

camp_fnc_completeJob = {
    params ["_id"];
    private _board = camp_state getOrDefault ["board", []];
    private _i = _board findIf { (_x select 0) == _id };
    if (_i < 0) exitWith {};
    private _type = (_board select _i) select 1;
    _board deleteAt _i;
    private _got = [];
    {
        if (_x == "veh") then {
            private _v = ["kw:uaz|kw:gaz|kw:offroad|C_Offroad_01_F"] call camp_fnc_findVeh;
            if (_v != "") then { (camp_state get "fob_vehicles") pushBack _v; _got pushBack _v };
        } else {
            private _c = [_x] call camp_fnc_findItem;
            if (_c != "") then { (camp_state get "fob_items") pushBackUnique _c; _got pushBack _c };
        };
    } forEach ((camp_boardCfg get "rewards") getOrDefault [_type, []]);
    if (_type == "search") then {   // the hunt is off in that area
        camp_alertAreas = (missionNamespace getVariable ["camp_alertAreas", []]) select { (_x select 0) distance2D (camp_opState get "pos") > 1500 };
        publicVariable "camp_alertAreas";
    };
    if (_type == "radar") then { camp_state set ["radar_down", (camp_state getOrDefault ["radar_down", 0]) + 1] };
    { [_x] call camp_fnc_storeWounds } forEach allPlayers;
    call camp_fnc_save;
    format ["Job done. Added to the FOB: %1.", if (_got isEqualTo []) then { "nothing this time" } else { (_got apply { getText (configFile >> "CfgWeapons" >> _x >> "displayName") }) joinString ", " }] remoteExec ["hint", 0];
    ["JOB_DONE", [["id", _id], ["type", _type], ["loot", _got joinString ","]]] call camp_fnc_log;
};

camp_fnc_findItem = {
    // "kw:a|kw:b|Exact" -> first class found in CfgWeapons or CfgMagazines
    params ["_spec"];
    private _found = "";
    {
        private _t = _x;
        if ((_t select [0, 3]) == "kw:") then {
            private _kw = toLower (_t select [3]);
            private _c = ("(getNumber (_x >> 'scope')) == 2 && { (toLower configName _x) find " + str _kw + " >= 0 }") configClasses (configFile >> "CfgWeapons");
            if (_c isEqualTo []) then { _c = ("(getNumber (_x >> 'scope')) == 2 && { (toLower configName _x) find " + str _kw + " >= 0 }") configClasses (configFile >> "CfgMagazines") };
            if (_c isNotEqualTo []) exitWith { _found = configName (_c select 0) };
        } else {
            if (isClass (configFile >> "CfgWeapons" >> _t) || { isClass (configFile >> "CfgMagazines" >> _t) }) exitWith { _found = _t };
        };
    } forEach (_spec splitString "|");
    _found
};

// ------------------------------------------------------------ client: the board
camp_fnc_boardClient = {
    waitUntil { !isNil "camp_state" };
    player addAction ["<t color='#ffd27f'>Job board</t>", {
        hint parseText (call camp_fnc_boardText);
        // one "Take" action per job for 45 s
        { player removeAction _x } forEach (player getVariable ["camp_jobActs", []]);
        private _acts = [];
        {
            _acts pushBack (player addAction [format ["<t color='#ffd27f'>  Take job %1: %2</t>", _forEachIndex + 1, _x select 2],
                { params ["", "", "", "_id"]; [_id] remoteExec ["camp_fnc_startJob", 2]; { player removeAction _x } forEach (player getVariable ["camp_jobActs", []]) },
                _x select 0, 1.4, false, true, "", "camp_activeOp == ''"]);
        } forEach (camp_state getOrDefault ["board", []]);
        player setVariable ["camp_jobActs", _acts];
        [_acts] spawn { params ["_a"]; sleep 45; { player removeAction _x } forEach _a };
    }, nil, 1.5, false, true, "", "isNull objectParent player && { (call camp_fnc_fob) isNotEqualTo [] } && { player distance2D (call camp_fnc_fob) < 60 }"];
};

if (isServer) then {
    [] spawn {
        sleep 20;   // after Antistasi's zones exist
        while { true } do { call camp_fnc_boardRefresh; sleep (camp_boardCfg get "refresh_s") };
    };
};
if (hasInterface) then { [] spawn camp_fnc_boardClient };
