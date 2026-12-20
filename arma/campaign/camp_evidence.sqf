/*
    Evidence: what you leave behind, and enemy patrols that read it.  (design notes, 19 Dec 2026)

    Traces (server list camp_evidence: [pos, kind, detail, created, ttl, found]):
      brass   where a player fired a burst, with the calibre ("5.56")               lasts 60 min
      door    a breaching or demolition charge went off next to a building             lasts 90 min
      body    an enemy killed by a player                                              lasts 45 min
      tracks  a player vehicle driving off-road on soft ground, with its heading       lasts 25 min (rain halves it)

    Every 5 s, each enemy group that isn't already fighting checks the traces within 25 m of its leader
    (bodies 40 m). Night cuts the odds unless they have night vision. A patrol that finds one reads it
    ("5.56 brass, not ours"), calls it in, and searches; the area's alert level goes up (camp_alertAreas:
    [pos, level 1-3, last change]). Level 2 sends a quick reaction force from the nearest enemy site; level 3
    puts every patrol within 1.5 km on the hunt. Levels drop by one every 20 min without anything new.
    The job board turns level 2+ areas into "Hunt the hunters" jobs.

    Human OPFOR players (and Zeus) see the patrols' reports as hints.
*/

camp_evCfg = createHashMapFromArray [
    ["ttl", createHashMapFromArray [["brass", 3600], ["door", 5400], ["body", 2700], ["tracks", 1500]]],
    ["find_r", createHashMapFromArray [["brass", 25], ["door", 25], ["body", 40], ["tracks", 25]]],
    ["find_p", createHashMapFromArray [["brass", 0.25], ["door", 0.7], ["body", 0.85], ["tracks", 0.4]]],   // per 5 s check, daylight
    ["night_mult", 0.35],
    ["decay_s", 1200],
    ["max", 400]
];
if (isNil "camp_evidence") then { camp_evidence = [] };
if (isNil "camp_alertAreas") then { camp_alertAreas = [] };

// calibres the enemy (Russian kit) uses: anything else is "not ours"
camp_evOurs = ["5.45", "7.62x39", "7.62x54", "9x18", "12.7", "14.5", "23mm", "30mm"];

camp_fnc_calibre = {
    // a readable calibre from a magazine class
    params ["_mag"];
    private _t = toLower (_mag + " " + getText (configFile >> "CfgMagazines" >> _mag >> "displayName") + " " + getText (configFile >> "CfgMagazines" >> _mag >> "ammo"));
    private _table = [["556", "5.56"], ["5.56", "5.56"], ["762x51", "7.62 NATO"], ["7.62x51", "7.62 NATO"], ["m80", "7.62 NATO"],
                      ["762x39", "7.62x39"], ["7.62x39", "7.62x39"], ["762x54", "7.62x54"], ["7.62x54", "7.62x54"],
                      ["545", "5.45"], ["5.45", "5.45"], ["9x19", "9mm"], ["9mm", "9mm"], ["9x18", "9x18"],
                      ["45acp", ".45"], [".45", ".45"], ["338", ".338"], ["300blk", ".300 BLK"], ["127x99", ".50"], ["50bmg", ".50"], [".50", ".50"],
                      ["127x108", "12.7"], ["12.7", "12.7"], ["12g", "12 gauge"], ["12 gauge", "12 gauge"], ["buck", "12 gauge"]];
    private _i = _table findIf { (_t find (_x select 0)) >= 0 };
    if (_i < 0) then { "brass" } else { (_table select _i) select 1 }
};

camp_fnc_addEvidence = {
    // server
    params ["_pos", "_kind", ["_detail", ""]];
    if (!isServer) exitWith { _this remoteExec ["camp_fnc_addEvidence", 2] };
    // don't stack traces of the same kind on top of each other
    if ((camp_evidence findIf { (_x select 1) == _kind && { ((_x select 0) distance2D _pos) < 12 } && { !(_x select 5) } }) >= 0) exitWith {};
    private _ttl = (camp_evCfg get "ttl") getOrDefault [_kind, 1800];
    if (_kind == "tracks" && { rain > 0.5 }) then { _ttl = _ttl / 2 };
    camp_evidence pushBack [_pos, _kind, _detail, time, _ttl, false];
    if (count camp_evidence > (camp_evCfg get "max")) then { camp_evidence deleteAt 0 };
};

camp_fnc_raiseAlert = {
    // server: [pos, by, what] -> alert level in that area goes up
    params ["_pos", ["_by", 1], ["_what", ""]];
    private _i = camp_alertAreas findIf { ((_x select 0) distance2D _pos) < 1200 };
    private _lvl = 0;
    if (_i >= 0) then {
        private _a = camp_alertAreas select _i;
        _lvl = (((_a select 1) + _by) min 3);
        _a set [1, _lvl]; _a set [2, time];
    } else {
        _lvl = _by min 3;
        camp_alertAreas pushBack [_pos, _lvl, time];
    };
    publicVariable "camp_alertAreas";
    ["ALERT", [["grid", mapGridPosition _pos], ["level", _lvl], ["why", _what]]] call camp_fnc_log;
    if (_lvl >= 2) then { [_pos, _lvl] spawn camp_fnc_qrf };
    _lvl
};

camp_fnc_qrf = {
    // quick reaction force from the nearest enemy site (or 1.5 km out), searching the area
    params ["_pos", "_lvl"];
    if (time < (missionNamespace getVariable ["camp_lastQrf", -999]) + 300) exitWith {};   // one every 5 min at most
    camp_lastQrf = time;
    private _zones = if (isNil "camp_fnc_enemyZones") then { [] } else { call camp_fnc_enemyZones };
    private _from = _pos getPos [1500, random 360];
    if (_zones isNotEqualTo []) then {
        private _near = [_zones, [], { (_x select 0) distance2D _pos }, "ASCEND"] call BIS_fnc_sortBy;
        if (((_near select 0) select 0) distance2D _pos < 5000) then { _from = (_near select 0) select 0 };
    };
    private _g = [_from, 6 + 2 * _lvl] call camp_fnc_spawnLoose;
    if (isNull _g) exitWith {};
    { deleteWaypoint _x } forEachReversed waypoints _g;
    _g setBehaviour "AWARE"; _g setSpeedMode "FULL";
    private _wp = _g addWaypoint [_pos, 150]; _wp setWaypointType "SAD";
    if (_lvl >= 3) then {
        // every patrol nearby joins the hunt
        { if (side _x == (call camp_fnc_enemySide) && { (leader _x) distance2D _pos < 1500 } && { _x != _g }) then {
            private _w = _x addWaypoint [_pos, 200]; _w setWaypointType "SAD"; _x setCurrentWaypoint _w } } forEach allGroups;
    };
    ["QRF", [["grid", mapGridPosition _pos], ["level", _lvl], ["from", mapGridPosition _from]]] call camp_fnc_log;
};

camp_fnc_spawnLoose = {
    // an enemy squad that isn't part of the current operation (so it doesn't count toward "clear")
    params ["_pos", "_size"];
    if (!isNil "camp_fnc_enemyMult") then { _size = round (_size * ([_pos] call camp_fnc_enemyMult)) };
    private _cls = [_size] call camp_fnc_infantryGroup;
    if (_cls isEqualTo []) exitWith { grpNull };
    private _g = createGroup [call camp_fnc_enemySide, true];
    { _g createUnit [_x, _pos, [], 20, "FORM"] } forEach _cls;
    _g
};

camp_fnc_opforReport = {
    // what human OPFOR players and Zeus hear over the enemy net
    params ["_text"];
    private _foe = call camp_fnc_enemySide;
    { if (side group _x == _foe || { !isNull getAssignedCuratorLogic _x }) then { _text remoteExec ["hint", _x] } } forEach allPlayers;
};

// ------------------------------------------------------------ patrols read traces (server)
camp_fnc_evLoop = {
    while { true } do {
        sleep 5;
        // age out
        camp_evidence = camp_evidence select { time - (_x select 3) < (_x select 4) };
        // alert levels cool down
        {
            if (time - (_x select 2) > (camp_evCfg get "decay_s")) then { _x set [1, (_x select 1) - 1]; _x set [2, time] };
        } forEach camp_alertAreas;
        private _before = count camp_alertAreas;
        camp_alertAreas = camp_alertAreas select { (_x select 1) > 0 };
        if (count camp_alertAreas != _before) then { publicVariable "camp_alertAreas" };
        if (camp_evidence isEqualTo []) then { continue };

        private _foe = call camp_fnc_enemySide;
        private _night = (sunOrMoon < 0.5);
        {
            private _g = _x;
            private _l = leader _g;
            if (side _g != _foe || { !alive _l } || { !isNull objectParent _l } || { behaviour _l == "COMBAT" }) then { continue };
            private _nv = (hmd _l) != "";
            {
                _x params ["_p", "_kind", "_detail", "", "", "_found"];
                if (_found) then { continue };
                if ((_l distance2D _p) > ((camp_evCfg get "find_r") getOrDefault [_kind, 25])) then { continue };
                private _pr = (camp_evCfg get "find_p") getOrDefault [_kind, 0.3];
                if (_night && { !_nv }) then { _pr = _pr * (camp_evCfg get "night_mult") };
                if (random 1 > _pr) then { continue };
                _x set [5, true];
                private _read = switch (_kind) do {
                    case "brass": { if (_detail in camp_evOurs) then { format ["%1 brass, ours. Someone was shooting here.", _detail] } else { format ["%1 brass. Not ours.", _detail] } };
                    case "door": { "A door's been blown." };
                    case "body": { "Found one of ours, dead." };
                    case "tracks": { format ["Fresh tire tracks off the road, heading %1.", _detail] };
                    default { "Found something." };
                };
                private _by = switch (_kind) do { case "body": { 2 }; case "door": { 2 }; case "brass": { [1, 0] select (_detail in camp_evOurs) }; default { 1 } };
                if (_by > 0) then { [_p, _by, _kind] call camp_fnc_raiseAlert };
                _g setBehaviour "AWARE";
                private _w = _g addWaypoint [_p, 120]; _w setWaypointType "SAD"; _g setCurrentWaypoint _w;
                [format ["<t color='#ff9b9b'>%1</t> near grid %2: %3", groupId _g, mapGridPosition _p, _read]] call camp_fnc_opforReport;
                ["EVIDENCE_FOUND", [["kind", _kind], ["detail", _detail], ["by", groupId _g], ["grid", mapGridPosition _p]]] call camp_fnc_log;
            } forEach camp_evidence;
        } forEach allGroups;
    };
};

camp_fnc_tracksLoop = {
    // player vehicles off-road on soft ground leave tracks
    while { true } do {
        sleep 8;
        {
            private _v = vehicle _x;
            if (_v == _x || { !(_v isKindOf "LandVehicle") } || { driver _v != _x } || { speed _v < 8 } || { isOnRoad _v }) then { continue };
            private _surf = toLower surfaceType getPosATL _v;
            if ((["concrete", "asphalt", "road", "tarmac", "pavement", "rock", "stone"] findIf { (_surf find _x) >= 0 }) >= 0) then { continue };
            private _last = _v getVariable ["camp_lastTrack", [0, 0, 0]];
            if ((_v distance2D _last) < 80) then { continue };
            _v setVariable ["camp_lastTrack", getPosATL _v];
            private _hd = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"] select ((round ((getDir _v) / 45)) mod 8);
            [getPosATL _v, "tracks", _hd] call camp_fnc_addEvidence;
        } forEach allPlayers;
    };
};

// ------------------------------------------------------------ clients report their own traces
camp_fnc_evClient = {
    player addEventHandler ["FiredMan", {
        params ["_unit", "_weapon", "_muzzle", "_mode", "_ammo", "_mag", "_proj"];
        // charges: watch where they go off
        if (_weapon == "Put") exitWith { [_proj] spawn camp_fnc_watchCharge };
        if (_weapon in ["Throw"]) exitWith {};
        // one brass trace per spot and burst
        if (time < (_unit getVariable ["camp_lastBrass", -99]) + 6) exitWith {};
        _unit setVariable ["camp_lastBrass", time];
        [getPosATL _unit, "brass", [_mag] call camp_fnc_calibre] remoteExec ["camp_fnc_addEvidence", 2];
    }];
};

camp_fnc_watchCharge = {
    params ["_charge"];
    private _p = getPosATL _charge;
    waitUntil { sleep 0.5; isNull _charge || { !alive _charge } };
    // went off (or picked up: then it's gone without a bang, and no building is damaged)
    if ((nearestObjects [_p, ["House"], 6]) isNotEqualTo []) then { [_p, "door", ""] remoteExec ["camp_fnc_addEvidence", 2] };
    [_p, 1500, 1, "an explosion"] remoteExec ["camp_fnc_shotNoise", 2];
};

if (isServer) then {
    addMissionEventHandler ["EntityKilled", {
        params ["_u", "_killer", "_inst"];
        if (!(_u isKindOf "CAManBase") || { side group _u != (call camp_fnc_enemySide) && { side _u != (call camp_fnc_enemySide) } }) exitWith {};
        private _by = if (isNull _inst) then { _killer } else { _inst };
        if (isPlayer _by || { side group _by == (call camp_fnc_side) }) then { [getPosATL _u, "body", ""] call camp_fnc_addEvidence };
    }];
    [] spawn camp_fnc_evLoop;
    [] spawn camp_fnc_tracksLoop;
    // charges set off through ACE (its explosives, and breaching mods built on it) never fire "Put":
    // ACE's detonate event (checked in ACE3 source, addons/explosives) covers them
    if (!isNil "CBA_fnc_addEventHandler") then {
        ["ace_explosives_detonate", {
            params ["_unit", "_explosive"];
            if (!isNull _explosive && { isPlayer _unit || { side group _unit == (call camp_fnc_side) } }) then {
                private _p = getPosATL _explosive;
                if ((nearestObjects [_p, ["House"], 6]) isNotEqualTo []) then { [_p, "door", ""] call camp_fnc_addEvidence };
                if (!isNil "camp_fnc_shotNoise") then { [_p, 1500, 1, "an explosion"] call camp_fnc_shotNoise };
            };
        }] call CBA_fnc_addEventHandler;
    };
};
if (hasInterface) then { [] spawn { waitUntil { !isNull player }; call camp_fnc_evClient } };
