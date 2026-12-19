/*
    Door recon gear, modelled on real kit.  (design notes, 19 Dec 2026)

      LH_TacMirror     tactical mirror on a pole (Salient-style). Starter kit. Narrow view, and the mirror
                       itself can be spotted.
      LH_PoleCam       under-door / pole camera (Zistos, EyeOn EyePole style). Unlocked by "Raid the supply
                       depot". Wider view, much harder to notice.
      LH_ThermalCam    thermal camera head for the pole (Tactical Electronics CORE kit as the reference).
                       Unlocked by "Build the MQ-9". Sees people through the dark, white-hot.

    Face a closed door within 2 m and use "Check the room" (scroll menu). You see the far side for up to
    10 s through a small screen. Everyone in the room may notice: the odds depend on the tool and on them
    (asleep: unlikely; alert because they heard you stack up: much likelier; veterans notice more).
    If they do, they shoot through the door, move to another spot, or get a grenade ready for when it opens.

    Stacking up: moving upright within 4 m of a door, or bumping into it, alerts the room for a minute.
*/

camp_doorCfg = createHashMapFromArray [
    // item -> [name, fov, notice chance, thermal, screen size]
    ["LH_TacMirror", ["Mirror", 0.35, 0.35, false, 0.22]],
    ["LH_PoleCam", ["Pole camera", 0.9, 0.12, false, 0.3]],
    ["LH_ThermalCam", ["Thermal camera", 0.9, 0.12, true, 0.3]]
];

camp_fnc_doorTool = {
    // the best door tool the player carries, or ""
    private _items = items player;
    private _t = "";
    { if (_x in _items) exitWith { _t = _x } } forEach ["LH_ThermalCam", "LH_PoleCam", "LH_TacMirror"];
    _t
};

camp_fnc_facingDoor = {
    // [house, door selection, door position (ASL)] for a door the player faces within 2 m, else []
    private _p0 = AGLToASL (positionCameraToWorld [0, 0, 0]);
    private _p1 = AGLToASL (positionCameraToWorld [0, 0, 2]);
    private _hit = lineIntersectsSurfaces [_p0, _p1, player, objNull, true, 1, "GEOM"];
    if (_hit isEqualTo []) exitWith { [] };
    private _h = (_hit select 0) select 2;
    if (isNull _h || { !(_h isKindOf "House") }) exitWith { [] };
    private _sel = ((_h intersect [ASLToAGL _p0, ASLToAGL _p1]) apply { toLower (_x select 0) }) select { (_x find "door") >= 0 };
    if (_sel isEqualTo []) exitWith { [] };
    [_h, _sel select 0, (_hit select 0) select 0]
};

camp_fnc_roomUnits = {
    // enemies on the far side of the door (inside the building, close to it)
    params ["_h", "_doorPos"];
    private _foe = call camp_fnc_enemySide;
    (allUnits select { side group _x == _foe && { alive _x } && { (getPosASL _x) distance _doorPos < 12 } && { (nearestBuilding _x) == _h } })
};

camp_fnc_checkRoom = {
    private _tool = call camp_fnc_doorTool;
    if (_tool == "") exitWith { hint "You need a mirror or a pole camera." };
    private _d = call camp_fnc_facingDoor;
    if (_d isEqualTo []) exitWith { hint "Face a closed door." };
    _d params ["_h", "_door", "_doorPos"];
    (camp_doorCfg get _tool) params ["_name", "_fov", "", "_thermal", "_size"];
    // the camera looks through the gap at the bottom of the door, into the room
    private _into = vectorNormalized ((_doorPos vectorDiff (eyePos player)) vectorMultiply 1);
    _into set [2, 0];
    private _camPos = (_doorPos vectorAdd (_into vectorMultiply 0.25));
    _camPos set [2, ((getPosASL player) select 2) + ([0.08, 0.05] select (_tool != "LH_TacMirror"))];
    if (!isNil "camp_doorCam") then { camp_doorCam cameraEffect ["terminate", "back", "lhdoor"]; camDestroy camp_doorCam };
    camp_doorCam = "camera" camCreate (ASLToAGL _camPos);
    camp_doorCam camSetTarget (ASLToAGL (_camPos vectorAdd (_into vectorMultiply 10)));
    camp_doorCam camSetFov _fov;
    camp_doorCam camCommit 0;
    camp_doorCam cameraEffect ["internal", "back", "lhdoor"];
    "lhdoor" setPiPEffect ([[0], [2]] select _thermal);
    private _disp = findDisplay 46;
    private _ctl = _disp ctrlCreate ["RscPicture", -1];
    private _w = safeZoneW * _size; private _hgt = _w * 0.75 * (getResolution select 4);
    _ctl ctrlSetPosition [0.5 - _w / 2, safeZoneY + safeZoneH * 0.55, _w, _hgt];
    _ctl ctrlSetText "#(argb,512,384,1)r2t(lhdoor,1.333)";
    _ctl ctrlCommit 0;
    // what's in the room may notice
    [_h, _doorPos, _tool] remoteExec ["camp_fnc_doorNotice", 2];
    ["DOOR_CHECK", [["tool", _name]]] call camp_fnc_log;
    [_ctl] spawn {
        params ["_ctl"];
        private _t0 = time;
        waitUntil { sleep 0.1; time - _t0 > 10 || { speed player > 3 } || { !alive player } };
        ctrlDelete _ctl;
        camp_doorCam cameraEffect ["terminate", "back", "lhdoor"]; camDestroy camp_doorCam; camp_doorCam = nil;
    };
};

camp_fnc_doorNotice = {
    // server: does the room notice, and what does it do
    params ["_h", "_doorPos", "_tool"];
    private _base = (camp_doorCfg get _tool) select 2;
    {
        private _u = _x;
        private _p = _base;
        if (_u getVariable ["camp_asleep", false]) then { _p = _p * 0.2 };
        if ((_u getVariable ["camp_alertUntil", -1]) > time) then { _p = _p * 2.2 };
        if ((_u getVariable ["camp_persona", ""]) == "veteran") then { _p = _p * 1.5 };
        if (random 1 > (_p min 0.95)) then { continue };
        _u setVariable ["camp_asleep", false, true];
        _u setVariable ["camp_alertUntil", time + 120, true];
        private _r = random 1;
        switch (true) do {
            case (_r < 0.4): {
                // shoot through the door
                [_u, _doorPos] spawn { params ["_u", "_d"]; sleep (0.5 + random 1.5); _u doSuppressiveFire _d; sleep 4; _u doWatch objNull };
                ["DOOR_REACT", [["what", "shoots through the door"]]] call camp_fnc_log;
            };
            case (_r < 0.7): {
                // moves to another spot in the building
                private _bp = (_h buildingPos -1) select { (AGLToASL _x) distance _doorPos > 4 };
                if (_bp isNotEqualTo []) then { _u doMove (selectRandom _bp) };
                ["DOOR_REACT", [["what", "relocates"]]] call camp_fnc_log;
            };
            default {
                // gets a grenade ready for when the door opens
                if !("HandGrenade" in magazines _u || { "rhs_mag_rgd5" in magazines _u }) then { _u addMagazine (["HandGrenade", "rhs_mag_rgd5"] select (isClass (configFile >> "CfgMagazines" >> "rhs_mag_rgd5"))) };
                [_u, _h, _doorPos] spawn camp_fnc_grenadeReady;
                ["DOOR_REACT", [["what", "grenade ready"]]] call camp_fnc_log;
            };
        };
    } forEach ([_h, _doorPos] call camp_fnc_roomUnits);
};

camp_fnc_grenadeReady = {
    // throws when a player is in the doorway (the door is open or gone), for up to 2 minutes
    params ["_u", "_h", "_doorPos"];
    private _t0 = time;
    waitUntil { sleep 0.3; !alive _u || { time - _t0 > 120 } || { (allPlayers findIf { ((getPosASL _x) distance _doorPos) < 3 && { ([_u, "VIEW", _x] checkVisibility [eyePos _u, eyePos _x]) > 0.2 } }) >= 0 } };
    if (!alive _u || { time - _t0 > 120 }) exitWith {};
    private _muz = ["HandGrenadeMuzzle", "rhs_mag_rgd5Muzzle"] select ("rhs_mag_rgd5" in magazines _u);
    _u forceWeaponFire [_muz, _muz];
};

camp_fnc_stackLoop = {
    // client: stacking up loudly at a door alerts the room
    while { true } do {
        sleep 1;
        if (!alive player || { !isNull objectParent player }) then { continue };
        if (stance player != "STAND" || { speed player < 2 }) then { continue };
        private _h = nearestBuilding player;
        if (isNull _h || { player distance _h > 10 }) then { continue };
        private _d = call camp_fnc_facingDoor;
        if (_d isEqualTo []) then { continue };
        if (time < (player getVariable ["camp_stackT", -99]) + 20) then { continue };
        player setVariable ["camp_stackT", time];
        [_d select 0, _d select 2] remoteExec ["camp_fnc_heardStack", 2];
    };
};

camp_fnc_heardStack = {
    params ["_h", "_doorPos"];
    { if !(_x getVariable ["camp_asleep", false]) then { _x setVariable ["camp_alertUntil", time + 60, true] } } forEach ([_h, _doorPos] call camp_fnc_roomUnits);
};

if (hasInterface) then {
    [] spawn {
        waitUntil { !isNull player };
        player addAction ["<t color='#c8e6ff'>Check the room</t>", { call camp_fnc_checkRoom }, nil, 6, false, true, "",
            "isNull objectParent player && { (call camp_fnc_doorTool) != '' } && { (call camp_fnc_facingDoor) isNotEqualTo [] }"];
        [] spawn camp_fnc_stackLoop;
    };
};
