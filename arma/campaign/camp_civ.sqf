/*
    Civilians hear you; cameras see you.  (design notes, 19 Dec 2026; our own take on the idea)

    HOUSES ARE EARS. No AI lives in them: each residential building within earshot of a noise runs a small
    decision tree, every 3 s:
        quiet -> (dog barks) -> wakes (about 30 s of noise at night; at once by day or for gunfire)
              -> looks out (sees you only if you're close, lit, or it's daylight; otherwise they only hear)
              -> calls it in (1 to 2 minutes later, only if what they saw or heard is suspicious enough)
              -> one police car checks the spot they describe ("loud engine heading north"), not your exact position
              -> the military comes only if the police find something (you, a trace, or they get shot).
    Each step takes time and can be broken: leave before they look out and it's a non-event. A quiet minute
    and a half and they go back to bed. Shooting a dog wakes the street (and the shot is noise of its own).

    Noise comes from: your footsteps (running is louder; crouching nearly silent), engines (a DPV, quad or
    motorbike carries a long way, a tank further still), gunfire (suppressed or not) and explosions.
    Night matters: people asleep, and from inside a dark house they can't see you unless you're lit.

    CAMERAS (Safe City style): placed at main-road junctions in towns. They read plates and faces:
        a vehicle seen by 3 different cameras within 30 min is flagged (alert, police sent ahead of it);
        a face seen by 3 cameras is matched (alert). Masks (balaclava, shemagh...) beat face recognition.
        Back roads have no cameras; a different vehicle has a clean plate; shooting a camera works
        but "camera offline" makes the police come and look.
    Human OPFOR players and Zeus get "Camera 12: movement" with a live picture-in-picture view (Ctrl+Shift+C).
*/

camp_civCfg = createHashMapFromArray [
    ["tick", 3],
    ["wake_s", 30], ["call_s", [60, 120]], ["calm_s", 90],
    ["house_max", 25],
    ["dog_share", 0.25],
    ["dog_classes", ["Fin_random_F", "Alsatian_Random_F"]],
    ["cam_max", 40], ["cam_range", 60], ["cam_fov", 40], ["cam_window_s", 1800],
    ["masks", ["balaclava", "bala", "shemag", "shemagh", "mask", "scarf", "bandana", "gaiter", "neck"]],
    ["cam_classes", ["Land_SecurityCamera_01_F", "Land_CCTV_Camera_01_F", "Land_PortableCamera_01_F", "Land_Camera_01_F", "Land_TripodScreen_01_dual_v1_F", "Land_PortableLight_single_F"]]
];
if (isNil "camp_houses") then { camp_houses = createHashMap };
if (isNil "camp_noise") then { camp_noise = [] };    // one-off noises: [pos, radius, sev, what, time]

camp_fnc_isNight = { dayTime < 6 || { dayTime > 22 } };

// ------------------------------------------------------------ noise
camp_fnc_moveNoise = {
    // [radius, severity 0-1, what] for a player right now
    params ["_u"];
    private _v = vehicle _u;
    if (_v != _u) exitWith {
        if (driver _v != _u || { !isEngineOn _v }) exitWith { [0, 0, ""] };
        private _n = toLower (typeOf _v + " " + getText (configFile >> "CfgVehicles" >> typeOf _v >> "displayName"));
        private _base = switch (true) do {
            case (_v isKindOf "Helicopter"): { [1500, 0.6, "helicopter"] };
            case (_v isKindOf "Tank" || { _v isKindOf "Tracked_APC" }): { [400, 0.9, "tracks and a big engine"] };
            case ((["dpv", "quad", "atv", "motor", "dirt", "bike", "lsv", "prowler", "qilin", "polaris"] findIf { (_n find _x) >= 0 }) >= 0): { [220, 0.6, "a loud engine"] };
            case (_v isKindOf "Truck_F" || { (_n find "truck") >= 0 } || { (_n find "ural") >= 0 } || { (_n find "kamaz") >= 0 }): { [200, 0.5, "a truck"] };
            default { [90, 0.35, "a car"] };
        };
        _base params ["_r", "_sev", "_what"];
        private _hd = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"] select ((round ((getDir _v) / 45)) mod 8);
        [_r * (0.6 + ((speed _v) min 100) / 100), _sev, format ["%1 heading %2", _what, _hd]]
    };
    private _s = speed _u;
    switch (true) do {
        case (_s > 14): { [30, 0.25, "someone running"] };
        case (_s > 7): { [14, 0.12, "footsteps"] };
        case (stance _u in ["CROUCH", "PRONE"]): { [2, 0.05, "footsteps"] };
        case (_s > 1): { [6, 0.1, "footsteps"] };
        default { [0, 0, ""] };
    }
};

camp_fnc_shotNoise = {
    // server: a player fired or set off a charge
    params ["_pos", "_r", "_sev", "_what"];
    camp_noise pushBack [_pos, _r, _sev, _what, time];
};

camp_fnc_lit = {
    // can a neighbour see this player at night from inside a dark house?
    params ["_u"];
    private _v = vehicle _u;
    (_v != _u && { isLightOn _v }) || { _u isFlashlightOn (currentWeapon _u) }
    || { ((nearestObjects [_u, ["Lamps_base_F", "PowerLines_base_F", "Land_PowerPoleWooden_L_F"], 15]) findIf { lightIsOn _x == "ON" || { lightIsOn _x == "AUTO" } }) >= 0 }
};

// ------------------------------------------------------------ houses (server)
camp_fnc_houseKey = { params ["_h"]; private _p = getPosATL _h; format ["%1_%2", round (_p select 0), round (_p select 1)] };

camp_fnc_hasDog = {
    // fixed per house (so the same house always has its dog)
    params ["_h"];
    private _p = getPosATL _h;
    ((round ((_p select 0) * 7 + (_p select 1) * 13)) mod 100) < (100 * (camp_civCfg get "dog_share"))
};

camp_fnc_hear = {
    // one house hears one noise this tick
    params ["_h", "_srcPos", "_sev", "_what", "_who", "_shot"];
    private _k = [_h] call camp_fnc_houseKey;
    private _s = camp_houses getOrDefault [_k, [0, time, time, 0, "", [_h] call camp_fnc_hasDog, -1, getPosATL _h]];
    _s params ["_stage", "_first", "_last", "_susp", "_info", "_dog", "_callAt"];
    if (_stage >= 4) exitWith {};
    if (time - _last > (camp_civCfg get "calm_s")) then { _first = time; _stage = 0; _susp = 0 };   // a fresh disturbance
    _last = time;
    private _night = call camp_fnc_isNight;
    _susp = (_susp + _sev * ([0.15, 0.3] select _night)) min 1;
    if (_shot) then { _susp = (_susp + 0.8) min 1 };
    switch (true) do {
        case (_stage == 0 && { _dog } && { _night }): {
            _stage = 1;
            [_h, _who] call camp_fnc_dogBark;
        };
        case (_stage < 2 && { _shot || { !_night } || { (time - _first) > (camp_civCfg get "wake_s") && { random 1 < (_sev * 0.6 + ([0, 0.25] select _dog)) } } }): {
            _stage = 2;
        };
        case (_stage == 2 && { (time - _first) > ([45, 12] select (!_night || _shot)) }): {
            // looks out of the window
            private _eye = (AGLToASL (getPosATL _h)) vectorAdd [0, 0, 2.5];
            _eye = _eye vectorAdd ((vectorNormalized ((AGLToASL _srcPos) vectorDiff _eye)) vectorMultiply ((boundingBoxReal _h select 2) * 0.6));
            private _close = (_who distance2D _h) < ([25, 90] select !_night);
            private _seen = !isNull _who && { _close || { [_who] call camp_fnc_lit } } && { ([objNull, "VIEW"] checkVisibility [_eye, eyePos _who]) > 0.3 };
            if (_seen) then {
                private _armed = (primaryWeapon _who) != "" && { isNull objectParent _who };
                _info = if (_armed) then { format ["armed men, %1", ["they look military", "with guns"] select (random 1 < 0.5)] } else { _what };
                _susp = (_susp + ([0.3, 0.7] select _armed)) min 1;
            } else { _info = _what };
            _stage = 3;
            (camp_civCfg get "call_s") params ["_c0", "_c1"];
            _callAt = time + ([_c0 + random (_c1 - _c0), 20 + random 30] select _shot);
        };
        case (_stage == 3 && { time > _callAt }): {
            if (_susp >= 0.5) then {
                _stage = 4;
                private _heading = if (isNull _who) then { "" } else { ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"] select ((round ((getDir (vehicle _who)) / 45)) mod 8) };
                // what they report: where they heard it, pushed a bit along the heading; never your exact spot
                private _rep = (getPosATL _h) getPos [150 + random 150, if (isNull _who) then { random 360 } else { getDir (vehicle _who) }];
                [_rep, [_info, format ["%1, heading %2", _info, _heading]] select (_heading != ""), getPosATL _h] spawn camp_fnc_police;
                ["CIV_CALL", [["grid", mapGridPosition _h], ["info", _info], ["susp", _susp toFixed 2], ["night", _night]]] call camp_fnc_log;
            } else { _stage = 2 };
        };
        default {};
    };
    camp_houses set [_k, [_stage, _first, _last, _susp, _info, _dog, _callAt, getPosATL _h]];
};

camp_fnc_civLoop = {
    while { true } do {
        sleep (camp_civCfg get "tick");
        // calm houses forget
        { if (time - ((_y select 2)) > 600) then { camp_houses deleteAt _x } } forEach +camp_houses;
        private _src = [];
        {
            if (side group _x == (call camp_fnc_side)) then {
                ([_x] call camp_fnc_moveNoise) params ["_r", "_sev", "_what"];
                if (_r > 1) then { _src pushBack [getPosATL _x, _r, _sev, _what, _x, false] };
            };
        } forEach allPlayers;
        { _src pushBack [_x select 0, _x select 1, _x select 2, _x select 3, objNull, true] } forEach camp_noise;
        camp_noise = [];
        {
            _x params ["_p", "_r", "_sev", "_what", "_who", "_shot"];
            private _hs = (nearestObjects [_p, ["House"], _r min 1200]) select { alive _x && { count (_x buildingPos -1) >= 2 } };
            { [_x, _p, _sev, _what, _who, _shot] call camp_fnc_hear } forEach (_hs select [0, camp_civCfg get "house_max"]);
        } forEach _src;
    };
};

// ------------------------------------------------------------ dogs
camp_fnc_dogBark = {
    // a dog shows up at the house and faces the noise (one per house, at most 6 around)
    params ["_h", "_who"];
    if (count (missionNamespace getVariable ["camp_dogs", []]) >= 6) exitWith {};
    private _d = createAgent [selectRandom (camp_civCfg get "dog_classes"), (getPosATL _h) getPos [6, random 360], [], 4, "NONE"];
    if (isNull _d) exitWith {};
    if (!isNull _who) then { _d setDir (_d getDir _who) };
    _d setVariable ["camp_dog", true, true];
    _d setVariable ["camp_dogHouse", getPosATL _h];
    _d playMoveNow "Dog_Idle_Bark";      // first-night check: animation name
    (missionNamespace getVariable ["camp_dogs", []]) pushBack _d;
    camp_dogs = (missionNamespace getVariable ["camp_dogs", []]) select { alive _x };
    [_d] spawn { params ["_d"]; sleep 300; if (alive _d) then { deleteVehicle _d } };
};

// ------------------------------------------------------------ police
camp_fnc_police = {
    // one car comes to check what was reported; the military only if they find something
    params ["_pos", "_info", "_from"];
    if (time < (missionNamespace getVariable ["camp_lastPolice", -999]) + 240) exitWith {};
    camp_lastPolice = time;
    private _foe = call camp_fnc_enemySide;
    // start from the nearest town edge, 1-2 km out
    private _loc = nearestLocations [_pos, ["NameCityCapital", "NameCity", "NameVillage"], 4000];
    private _start = if (_loc isEqualTo []) then { _pos getPos [1500, random 360] } else { (locationPosition (_loc select 0)) getPos [100, random 360] };
    if (_start distance2D _pos < 600) then { _start = _pos getPos [1000 + random 800, random 360] };
    private _road = [_start, 400] call BIS_fnc_nearestRoad;
    if (!isNull _road) then { _start = getPosATL _road };
    private _vehs = if (isNil "A3A_faction_occ") then { [] } else { A3A_faction_occ getOrDefault ["vehiclesPolice", []] };
    private _vc = if (_vehs isNotEqualTo []) then { selectRandom _vehs } else { ["kw:police|kw:gendarm|kw:uaz|C_Offroad_01_F"] call camp_fnc_findVeh };
    if (_vc == "") exitWith {};
    private _v = createVehicle [_vc, _start, [], 0, "NONE"];
    private _g = createGroup [_foe, true];
    for "_i" from 1 to 2 do {
        private _u = objNull;
        if (!isNil "A3A_fnc_createUnit") then { _u = [_g, "loadouts_occ_police_Standard", _start, [], 5, "NONE"] call A3A_fnc_createUnit };
        if (isNull _u) then { _u = _g createUnit [["kw:police|kw:gendarm|O_Soldier_F"] call camp_fnc_findVeh, _start, [], 5, "NONE"] };
        if (_i == 1) then { _u moveInDriver _v } else { _u moveInCargo _v };
    };
    private _crewN = count units _g;   // dead units leave the group, so count the crew now
    _g setBehaviour "SAFE"; _g setSpeedMode "NORMAL";
    private _wp = _g addWaypoint [_pos, 60]; _wp setWaypointType "MOVE";
    private _wp2 = _g addWaypoint [_pos, 150]; _wp2 setWaypointType "SAD";
    ["POLICE", [["grid", mapGridPosition _pos], ["info", _info]]] call camp_fnc_log;
    [format ["Police dispatched to grid %1: caller reports %2.", mapGridPosition _pos, _info]] call camp_fnc_opforReport;
    private _t0 = time;
    private _found = "";
    while { time - _t0 < 600 && { _found == "" } } do {
        sleep 5;
        private _alive = (units _g) select { alive _x };
        if (count _alive < _crewN) exitWith { _found = "police under fire" };
        {
            private _cop = _x;
            if ((allPlayers findIf { (_cop knowsAbout _x) > 2.5 && { _cop distance2D _x < 400 } }) >= 0) exitWith { _found = "the police saw them" };
            if ((camp_evidence findIf { !(_x select 5) && { ((_x select 0) distance2D _cop) < 40 } }) >= 0) exitWith { _found = "the police found traces" };
        } forEach _alive;
    };
    if (_found != "") then {
        [_pos, [2, 3] select (_found == "police under fire"), _found] call camp_fnc_raiseAlert;
        [format ["Police at grid %1: %2. Requesting the military.", mapGridPosition _pos, _found]] call camp_fnc_opforReport;
    } else {
        // nothing: they drive off
        { deleteWaypoint _x } forEachReversed waypoints _g;
        _g addWaypoint [_start, 50];
        sleep 120;
        if ((allPlayers findIf { _x distance2D _v < 500 }) < 0) then { { deleteVehicle _x } forEach (units _g); deleteVehicle _v };
    };
};

// ------------------------------------------------------------ cameras (server)
camp_fnc_camPlace = {
    private _cls = (camp_civCfg get "cam_classes") select { isClass (configFile >> "CfgVehicles" >> _x) };
    if (_cls isEqualTo []) exitWith { ["CAMS", [["placed", 0], ["why", "no camera model"]]] call camp_fnc_log };
    private _cls1 = _cls select 0;
    camp_cams = [];
    private _towns = nearestLocations [[worldSize / 2, worldSize / 2], ["NameCityCapital", "NameCity", "NameVillage"], worldSize];
    {
        private _loc = _x;
        private _want = switch (type _loc) do { case "NameCityCapital": { 4 }; case "NameCity": { 3 }; default { 1 } };
        private _roads = ((locationPosition _loc) nearRoads 450) select {
            count (roadsConnectedTo _x) >= 3 && { ((getRoadInfo _x) select 0) in ["MAIN ROAD", "ROAD"] }
        };
        private _picked = [];
        {
            if (count _picked >= _want || { count camp_cams >= (camp_civCfg get "cam_max") }) exitWith {};
            private _r = _x;
            if ((_picked findIf { _x distance2D _r < 150 }) < 0) then {
                _picked pushBack _r;
                private _dirRoad = if ((roadsConnectedTo _r) isEqualTo []) then { 0 } else { _r getDir ((roadsConnectedTo _r) select 0) };
                private _p = (getPosATL _r) getPos [7, _dirRoad + 90];
                private _o = createVehicle [_cls1, _p, [], 0, "CAN_COLLIDE"];
                _o setDir (_o getDir _r);
                private _id = count camp_cams + 1;
                _o setVariable ["camp_camId", _id, true];
                camp_cams pushBack [_id, _o, AGLToASL (_p vectorAdd [0, 0, 3]), _o getDir _r, text _loc];
            };
        } forEach (_roads call BIS_fnc_arrayShuffle);
    } forEach _towns;
    publicVariable "camp_cams";
    ["CAMS", [["placed", count camp_cams], ["model", _cls1]]] call camp_fnc_log;
};

camp_fnc_masked = {
    params ["_u"];
    private _g = toLower (goggles _u + " " + getText (configFile >> "CfgGlasses" >> goggles _u >> "displayName"));
    ((camp_civCfg get "masks") findIf { (_g find _x) >= 0 }) >= 0
};

camp_fnc_camLoop = {
    private _seenV = createHashMap;   // vehicle netId -> [[camId, time], ...]
    private _seenF = createHashMap;   // player UID -> [[camId, time], ...]
    private _flagged = [];
    private _lastTrip = createHashMap;
    while { true } do {
        sleep 1.5;
        if (isNil "camp_cams") then { continue };
        private _win = camp_civCfg get "cam_window_s";
        {
            _x params ["_id", "_o", "_eye", "_dir", "_town"];
            if (isNull _o || { !alive _o }) then { continue };
            {
                private _u = _x;
                private _t = vehicle _u;
                if ((_t distance2D _o) > (camp_civCfg get "cam_range")) then { continue };
                if (abs ((((_o getDir _t) - _dir) + 540) mod 360 - 180) > (camp_civCfg get "cam_fov")) then { continue };
                if (([objNull, "VIEW"] checkVisibility [_eye, (getPosASL _t) vectorAdd [0, 0, 1]]) < 0.2) then { continue };
                if (_t != _u) then {
                    // number plate
                    private _k = netId _t;
                    private _h = (_seenV getOrDefault [_k, []]) select { time - (_x select 1) < _win };
                    if ((_h findIf { (_x select 0) == _id }) < 0) then { _h pushBack [_id, time] };
                    _seenV set [_k, _h];
                    if (count _h >= 3 && { !(_k in _flagged) }) then {
                        _flagged pushBack _k;
                        private _name = getText (configFile >> "CfgVehicles" >> typeOf _t >> "displayName");
                        private _hd = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"] select ((round ((getDir _t) / 45)) mod 8);
                        [getPosATL _o, 2, "plate flagged"] call camp_fnc_raiseAlert;
                        [(getPosATL _t) getPos [600, getDir _t], format ["a flagged %1 heading %2", _name, _hd], getPosATL _o] spawn camp_fnc_police;
                        [format ["<t color='#ff9b9b'>Safe City</t>: plate flagged, %1, camera %2 (%3), heading %4.", _name, _id, _town, _hd]] call camp_fnc_opforReport;
                        ["PLATE_FLAGGED", [["veh", typeOf _t], ["cam", _id], ["town", _town]]] call camp_fnc_log;
                    };
                } else {
                    // face, if they can see it
                    if (!([_u] call camp_fnc_masked) && { !(call camp_fnc_isNight) || { [_u] call camp_fnc_lit } } && { (_u distance2D _o) < 30 }) then {
                        private _k = getPlayerUID _u;
                        private _h = (_seenF getOrDefault [_k, []]) select { time - (_x select 1) < _win };
                        if ((_h findIf { (_x select 0) == _id }) < 0) then { _h pushBack [_id, time] };
                        _seenF set [_k, _h];
                        if (count _h == 3) then {
                            [getPosATL _o, 2, "face match"] call camp_fnc_raiseAlert;
                            [format ["<t color='#ff9b9b'>Safe City</t>: face match at camera %1 (%2).", _id, _town]] call camp_fnc_opforReport;
                            ["FACE_MATCH", [["cam", _id], ["town", _town]]] call camp_fnc_log;
                        };
                    };
                };
                if (time - (_lastTrip getOrDefault [_id, -99]) > 20) then {
                    _lastTrip set [_id, time];
                    [_id, _town] call camp_fnc_camTrip;
                };
            } forEach (allPlayers select { side group _x == (call camp_fnc_side) });
        } forEach camp_cams;
    };
};

camp_fnc_camTrip = {
    // OPFOR players and Zeus: "Camera 12: movement", Ctrl+Shift+C shows it
    params ["_id", "_town"];
    camp_lastCamTrip = _id; publicVariable "camp_lastCamTrip";
    [format ["Camera %1 (%2): movement. Ctrl+Shift+C to view.", _id, _town]] call camp_fnc_opforReport;
};

// ------------------------------------------------------------ OPFOR: live camera view (client)
camp_fnc_camView = {
    params [["_id", missionNamespace getVariable ["camp_lastCamTrip", 0]]];
    if (isNil "camp_cams") exitWith {};
    private _c = camp_cams select { (_x select 0) == _id };
    if (_c isEqualTo []) exitWith { hint "No camera to show." };
    (_c select 0) params ["", "_o", "_eye", "_dir"];
    if (!isNil "camp_camCam") then { camp_camCam cameraEffect ["terminate", "back", "lhcam"]; camDestroy camp_camCam };
    camp_camCam = "camera" camCreate (ASLToAGL _eye);
    camp_camCam camSetTarget ((ASLToAGL _eye) getPos [40, _dir]);
    camp_camCam camSetFov 0.6;
    camp_camCam camCommit 0;
    camp_camCam cameraEffect ["internal", "back", "lhcam"];
    "lhcam" setPiPEffect [0];
    private _d = findDisplay 46;
    private _ctl = _d ctrlCreate ["RscPicture", -1];
    _ctl ctrlSetPosition [safeZoneX + safeZoneW * 0.66, safeZoneY + safeZoneH * 0.05, safeZoneW * 0.32, safeZoneH * 0.32];
    _ctl ctrlSetText "#(argb,512,512,1)r2t(lhcam,1.0)";
    _ctl ctrlCommit 0;
    private _txt = _d ctrlCreate ["RscStructuredText", -1];
    _txt ctrlSetPosition [safeZoneX + safeZoneW * 0.66, safeZoneY + safeZoneH * 0.05, safeZoneW * 0.32, safeZoneH * 0.04];
    _txt ctrlSetStructuredText parseText format ["<t font='EtelkaMonospacePro' size='0.8' color='#e0e0e0'>CAM %1  %2</t>", _id, [daytime, "HH:MM:SS"] call BIS_fnc_timeToString];
    _txt ctrlCommit 0;
    [_ctl, _txt] spawn {
        params ["_ctl", "_txt"];
        sleep 15;
        ctrlDelete _ctl; ctrlDelete _txt;
        camp_camCam cameraEffect ["terminate", "back", "lhcam"]; camDestroy camp_camCam; camp_camCam = nil;
    };
};

// ------------------------------------------------------------ client
camp_fnc_civClient = {
    waitUntil { !isNull player };
    // gunfire and charges are noise (the server decides who hears it)
    player addEventHandler ["FiredMan", {
        params ["_unit", "_weapon", "_muzzle", "_mode", "_ammo"];
        if (time < (_unit getVariable ["camp_lastShotNoise", -99]) + 2) exitWith {};
        _unit setVariable ["camp_lastShotNoise", time];
        if (_weapon in ["Put", "Throw"]) exitWith {};
        private _supp = ((_unit weaponAccessories _muzzle) param [0, ""]) != "";
        private _r = switch (true) do {
            case (_supp): { 60 };
            case (_weapon == handgunWeapon _unit): { 500 };
            default { 900 };
        };
        [getPosATL _unit, _r, [0.6, 1] select !_supp, ["a muffled shot", "gunshots"] select !_supp] remoteExec ["camp_fnc_shotNoise", 2];
    }];
    // OPFOR / Zeus camera view key: Ctrl+Shift+C
    if (!isNil "CBA_fnc_addKeybind") then {
        ["Operation Long Haul", "lh_camview", ["View the last camera that tripped (OPFOR, Zeus)", ""], {
            if (side group player == (call camp_fnc_enemySide) || { !isNull getAssignedCuratorLogic player }) then { [] call camp_fnc_camView };
            true
        }, {}, [46, [true, true, false]]] call CBA_fnc_addKeybind;   // 46 = C
    };
};

if (isServer) then {
    addMissionEventHandler ["EntityKilled", {
        params ["_o", "_killer", "_inst"];
        // a dog: the street wakes up
        if (_o getVariable ["camp_dog", false]) exitWith {
            private _p = getPosATL _o;
            { [_x, _p, 1, "someone shot a dog", objNull, true] call camp_fnc_hear } forEach ((nearestObjects [_p, ["House"], 80]) select { count (_x buildingPos -1) >= 2 });
            ["DOG_SHOT", [["grid", mapGridPosition _p]]] call camp_fnc_log;
        };
        // a camera: offline means the police come and look
        private _id = _o getVariable ["camp_camId", -1];
        if (_id > 0) then {
            [getPosATL _o, 1, "camera offline"] call camp_fnc_raiseAlert;
            [getPosATL _o, format ["camera %1 offline", _id], getPosATL _o] spawn camp_fnc_police;
            [format ["<t color='#ff9b9b'>Safe City</t>: camera %1 offline.", _id]] call camp_fnc_opforReport;
        };
    }];
    [] spawn { sleep 15; call camp_fnc_camPlace; [] spawn camp_fnc_camLoop };
    [] spawn camp_fnc_civLoop;
};
if (hasInterface) then { [] spawn camp_fnc_civClient };
