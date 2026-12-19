/*
    ai_cas_sensor.sqf  -  the AI pilot's targeting pod (server). Loaded by ai_cas_init.sqf.

    State, shared with every client for the pod view (ai_cas_view.sqf):
        aicas_sensor   [x,y,z] ASL  where the pod's crosshairs are
        aicas_capture  object        what's captured (objNull = a ground point)
        aicas_fov      number        camera field of view (0.5 wide ... 0.015 narrow)
        aicas_pipMode  number        0 TV, 2 thermal, 7 inverted thermal (setPiPEffect modes per the wiki; 2 should look white hot)

    Talk-on commands from the voice service (cas_cmd "sensor"):
        slew_dir  dir=N..NW|toward|away  m=metres      slew_to  grid.* (digits / trp / jtac)
        zoom      dir=in|out                            mode     mode=tv|whot|bhot
        describe                                        capture  wrong=true|false
        reject    (pick the other candidate)
    Events back: "sensor" {los, desc, why}, "captured" {desc, grid, wrong}.
    The description uses only what the game knows: vehicles, people, buildings, roads, trees, water.
*/
aicas_sensor = [0, 0, 0]; aicas_capture = objNull; aicas_capPos = []; aicas_fov = 0.12; aicas_pipMode = 2;
aicas_candidates = [];

aicas_fnc_sensorPublish = {
    publicVariable "aicas_sensor"; publicVariable "aicas_capture"; publicVariable "aicas_fov"; publicVariable "aicas_pipMode";
};

aicas_fnc_sensorSet = {
    params ["_posAGL"];
    private _p = +_posAGL; _p resize 2;
    _p set [2, getTerrainHeightASL _p];
    aicas_sensor = _p;
    call aicas_fnc_sensorPublish;
};

aicas_fnc_bearingWord = {
    params ["_from", "_to"];
    ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"] select (round (((_from getDir _to) + 360) % 360 / 45) % 8)
};

aicas_fnc_los = {
    // can the pod see the crosshairs? [true] or [false, why]
    if (isNull aicas_plane || { !alive aicas_plane }) exitWith { [false, "I'm not on station"] };
    private _eye = (getPosASL aicas_plane) vectorAdd [0, 0, -3];
    private _pt = aicas_sensor vectorAdd [0, 0, 2];
    if ((_eye vectorDistance _pt) > 25000) exitWith { [false, "too far out"] };
    if (terrainIntersectASL [_eye, _pt]) exitWith { [false, "terrain in the way, I need a new angle"] };
    [true, ""]
};

aicas_fnc_kindWord = {
    params ["_o"];
    switch (true) do {
        case (_o isKindOf "Man"): { "a person" };
        case (_o isKindOf "Tank"): { "an armored vehicle" };
        case (_o isKindOf "Wheeled_APC_F" || { _o isKindOf "APC_Tracked_01_base_F" }): { "an armored vehicle" };
        case (_o isKindOf "Truck_F" || { (toLower typeOf _o) find "truck" >= 0 } || { (toLower typeOf _o) find "ural" >= 0 } || { (toLower typeOf _o) find "kamaz" >= 0 }): { "a truck" };
        case (_o isKindOf "StaticWeapon"): { "a gun position" };
        case (_o isKindOf "Car"): { "a car" };
        case (_o isKindOf "Air"): { "an aircraft" };
        default { "something" };
    };
};

aicas_fnc_candidates = {
    // things a JTAC would talk a pilot onto, near the crosshairs, closest first (not our side)
    private _c = ASLToAGL aicas_sensor;
    private _list = (_c nearEntities [["Car", "Tank", "StaticWeapon", "Man"], 120]) select {
        alive _x && { ((call aicas_fnc_side) getFriend (side group _x)) < 0.6 } && { !(_x in (crew aicas_plane)) }
    };
    // a crew inside a vehicle is the vehicle
    _list = _list select { isNull objectParent _x };
    [_list, [], { _x distance2D _c }, "ASCEND"] call BIS_fnc_sortBy
};

aicas_fnc_describe = {
    private _c = ASLToAGL aicas_sensor;
    private _parts = [];
    // what's under the crosshairs
    private _bld = count (nearestTerrainObjects [_c, ["BUILDING", "HOUSE", "CHURCH", "CHAPEL", "FUELSTATION", "HOSPITAL", "BUNKER", "FORTRESS"], 40, false, true]);
    private _roads = _c nearRoads 25;
    private _trees = count (nearestTerrainObjects [_c, ["TREE", "FOREST"], 30, false, true]);
    if (surfaceIsWater _c) then { _parts pushBack "water" };
    if (_roads isNotEqualTo []) then {
        private _n = count (roadsConnectedTo (_roads select 0));
        _parts pushBack (["a road", "a road junction"] select (_n > 2));
    };
    if (_bld > 0) then { _parts pushBack (if (_bld == 1) then { "one building" } else { format ["%1 buildings", _bld] }) };
    if (_trees > 5) then { _parts pushBack "trees" };
    if (_parts isEqualTo []) then { _parts pushBack "open ground" };
    private _desc = "crosshairs on " + (_parts joinString ", ");
    // the nearest few things that matter, with where they are from the crosshairs
    private _things = (call aicas_fnc_candidates) select [0, 3];
    {
        private _d = round (_x distance2D _c);
        private _w = [_x] call aicas_fnc_kindWord;
        private _mv = if (speed _x > 3) then { format [", moving %1", [_x, _x getPos [50, getDir _x]] call aicas_fnc_bearingWord] } else { "" };
        _desc = _desc + (if (_d < 15) then { format ["; %1 right under them%2", _w, _mv] } else { format ["; %1 %2 meters %3%4", _w, _d, [_c, _x] call aicas_fnc_bearingWord, _mv] });
    } forEach _things;
    _desc
};

aicas_fnc_sensorCmd = {
    params ["_h"];
    private _op = _h getOrDefault ["op", ""];
    private _j = call aicas_fnc_jtac;
    ["SENSOR", [["op", _op]]] call aicas_log;
    switch (_op) do {
        case "slew_dir": {
            private _m = _h getOrDefault ["m", 100];
            private _dir = _h getOrDefault ["dir", "N"];
            private _from = ASLToAGL aicas_sensor;
            private _brg = switch (_dir) do {
                case "toward": { _from getDir _j };
                case "away": { _j getDir _from };
                default { ([_dir] call aicas_fnc_compassToHdg) max 0 };
            };
            aicas_capture = objNull;
            [_from getPos [_m, _brg]] call aicas_fnc_sensorSet;
            ([] call aicas_fnc_los) params ["_ok", "_why"];
            if (_ok) then { ["sensor", [["los", true], ["desc", call aicas_fnc_describe]]] call aicas_fnc_send }
            else { ["sensor", [["los", false], ["why", _why]]] call aicas_fnc_send };
        };
        case "slew_to": {
            private _p = [_h] call aicas_fnc_targetPos;
            if (_p isEqualTo []) exitWith { ["sensor", [["los", false], ["why", "I couldn't find that point"]]] call aicas_fnc_send };
            aicas_capture = objNull;
            [_p] call aicas_fnc_sensorSet;
            ([] call aicas_fnc_los) params ["_ok", "_why"];
            if (_ok) then { ["sensor", [["los", true], ["desc", call aicas_fnc_describe]]] call aicas_fnc_send }
            else { ["sensor", [["los", false], ["why", _why]]] call aicas_fnc_send };
        };
        case "zoom": {
            aicas_fov = if ((_h getOrDefault ["dir", "in"]) == "in") then { (aicas_fov / 2) max 0.015 } else { (aicas_fov * 2) min 0.5 };
            call aicas_fnc_sensorPublish;
        };
        case "mode": {
            aicas_pipMode = switch (_h getOrDefault ["mode", "whot"]) do { case "tv": { 0 }; case "bhot": { 7 }; default { 2 } };
            call aicas_fnc_sensorPublish;
        };
        case "describe": {
            ([] call aicas_fnc_los) params ["_ok", "_why"];
            if (_ok) then { ["sensor", [["los", true], ["desc", call aicas_fnc_describe]]] call aicas_fnc_send }
            else { ["sensor", [["los", false], ["why", _why]]] call aicas_fnc_send };
        };
        case "capture";
        case "reject": {
            private _cands = call aicas_fnc_candidates;
            private _wrong = false;
            private _pick = objNull;
            if (_op == "reject") then {
                // the other candidate: the next one after what we had
                _cands = _cands - [aicas_capture];
                if (_cands isNotEqualTo []) then { _pick = _cands select 0 };
            } else {
                if (_cands isNotEqualTo []) then {
                    _pick = _cands select 0;
                    // pilot mistake: grabs the second-closest thing
                    if ((_h getOrDefault ["wrong", false]) && { count _cands > 1 }) then { _pick = _cands select 1; _wrong = true };
                };
            };
            aicas_capture = _pick;
            private _pos = if (isNull _pick) then { ASLToAGL aicas_sensor } else { getPosATL _pick };
            aicas_capPos = _pos;
            [_pos] call aicas_fnc_sensorSet;
            private _desc = if (isNull _pick) then { "the point under my crosshairs" } else {
                format ["%1%2", [_pick] call aicas_fnc_kindWord, if (speed _pick > 3) then { ", moving" } else { "" }]
            };
            private _grid = mapGridPosition _pos;
            ["CAPTURE", [["obj", typeOf _pick], ["wrong", _wrong], ["grid", _grid], ["candidates", count _cands]]] call aicas_log;
            ["captured", [["desc", _desc], ["grid", _grid], ["wrong", _wrong]]] call aicas_fnc_send;
        };
    };
};

// the crosshairs ride a captured target
[] spawn {
    while { true } do {
        sleep 0.5;
        if (!isNull aicas_capture && { alive aicas_capture }) then {
            if ((getPosASL aicas_capture) distance2D aicas_sensor > 3) then { [getPosATL aicas_capture] call aicas_fnc_sensorSet };
        };
    };
};
