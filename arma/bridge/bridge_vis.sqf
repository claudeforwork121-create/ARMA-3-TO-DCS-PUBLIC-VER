/*
    bridge_vis.sqf  -  what players in Arma see and hear of the DCS aircraft's weapons.
    Run by bridge_init.sqf on every machine (server and clients).

    In flight: each Hellfire, rocket or bomb DCS tracks is drawn along DCS's own path, using the
    mapped Arma ammo's model. While its motor burns (the Arma ammo's thrustTime) it has a glow
    and a smoke trail. Positions arrive 10 times a second (50 near the ground) and are carried
    forward every frame between updates.

    Sound: launch, in-flight and gun sounds are played on each machine where they happen, late
    by distance / 343 m/s, the way real sound arrives. Files come from the Arma game config (the
    weapon that fires the ammo, the ammo's own flight sound), so mods bring their own sounds.
    bridge_cfg "snd_launch" (ammo class -> file) overrides any of them. Impacts are the real Arma
    ammo going off, so they sound like any Arma explosion.

    Also here, because every machine needs them: the shadow aircraft's HitPart handler (it fires
    only on the shooter's machine) and the pure helpers the SQF-VM tests use.
*/

if (isNil "bridge_vis") then { bridge_vis = createHashMap; };
if (isNil "bridge_sndCache") then { bridge_sndCache = createHashMap; };

// ------------------------------------------------------------------ pure helpers (tested in SQF-VM)

// A config sound entry ("path", or ["path", vol, ...]) -> a file name playSound3D takes, or "".
// playSound3D wants the extension and no leading backslash for mod files.
bridge_fnc_sndFile = {
    params ["_p"];
    if (_p isEqualType []) then { _p = _p param [0, ""]; };
    if !(_p isEqualType "") exitWith { "" };
    if (_p == "") exitWith { "" };
    if ((_p select [0, 1]) == "\") then { _p = _p select [1]; };
    private _l = toLower _p;
    if ((_l find ".wss") < 0 && { (_l find ".ogg") < 0 } && { (_l find ".wav") < 0 }) then { _p = _p + ".wss"; };
    _p
};

// A model path from config -> what createSimpleObject takes ("" if none)
bridge_fnc_modelFile = {
    params ["_m"];
    if (_m == "") exitWith { "" };
    if ((_m select [0, 1]) == "\") then { _m = _m select [1]; };
    if ((toLower _m find ".p3d") < 0) then { _m = _m + ".p3d"; };
    _m
};

// Where a tracked weapon is now: last position carried forward along its velocity, with gravity
// for things that fall (bombs). At most 0.5 s ahead, so a lost track doesn't fly off.
bridge_fnc_visExtrap = {
    params ["_p", "_v", "_age", ["_cat", ""]];
    _age = (_age max 0) min 0.5;
    private _q = _p vectorAdd (_v vectorMultiply _age);
    if (_cat == "bomb") then { _q = _q vectorAdd [0, 0, -4.9 * _age * _age]; };
    _q
};

// Seconds until a sound made at _t0 reaches a listener _dist metres away, from now (_now).
bridge_fnc_sndWait = {
    params ["_dist", "_t0", "_now"];
    ((_dist / 343) - (_now - _t0)) max 0
};

// Relative bearing (degrees, 0 = nose, clockwise) -> clock position 1..12
bridge_fnc_clock = {
    params ["_rel"];
    private _c = round (((_rel % 360) + 360) % 360 / 30);
    if (_c == 0) then { 12 } else { _c }
};

// Arma ammo simulation -> what DCS needs to know about the hit
bridge_fnc_hitKind = {
    params ["_sim"];
    switch (toLower _sim) do {
        case "shotbullet": { "bullet" };
        case "shotspread": { "bullet" };
        case "shotshell": { "shell" };
        case "shotrocket": { "rocket" };
        case "shotmissile": { "missile" };
        default { "other" };
    }
};

// Model coordinates from worldToModel ([right, forward, up]) -> [forward, right, up] for DCS
bridge_fnc_modelToBody = {
    params ["_m"];
    [_m select 1, _m select 0, _m select 2]
};

// Stand-in aircraft timing. Updates reach a client unevenly (DCS -> server -> client), and
// counting the age of the newest update from when it ARRIVED makes a moving aircraft jump by
// speed x arrival jitter. Instead keep the smallest (arrival - DCS time) seen, which is the clock
// offset plus the best delivery time, and count age from the DCS time stamp. It creeps up by
// 2 ms a second so a lucky fast packet or clock drift can't pin it. Returns [offset, age].
bridge_fnc_clockFit = {
    params ["_off", "_tLast", "_arrive", "_ts", "_now"];
    private _o = (_off + 0.002 * ((_arrive - _tLast) max 0)) min (_arrive - _ts);
    [_o, (_now - (_ts + _o)) max 0]
};

// Turn the drawn attitude toward the newest one a little each frame (_k = 0..1), so 20-30
// updates a second don't show as steps. Returns [dir, up], kept at right angles.
bridge_fnc_smoothAxes = {
    params ["_d", "_u", "_td", "_tu", "_k"];
    private _nd = vectorNormalized (_d vectorAdd ((_td vectorDiff _d) vectorMultiply _k));
    private _nu = _u vectorAdd ((_tu vectorDiff _u) vectorMultiply _k);
    _nu = vectorNormalized (_nu vectorDiff (_nd vectorMultiply (_nu vectorDotProduct _nd)));
    [_nd, _nu]
};

// Mirrored units: send again only if it moved more than 0.5 m, turned more than 10 degrees, or
// hasn't been sent for _keep seconds (so DCS knows it's still there)
bridge_fnc_unitDue = {
    params ["_lp", "_ld", "_lt", "_p", "_d", "_now", ["_keep", 3]];
    private _turn = abs ((((_d - _ld) % 360) + 540) % 360 - 180);
    (_lp distance2D _p) > 0.5 || { _turn > 10 } || { (_now - _lt) > _keep }
};

// ------------------------------------------------------------------ sounds (needs the game)

// first sample of a CfgSoundSets class
bridge_fnc_sndFromSet = {
    params ["_set"];
    private _out = "";
    {
        if (_out == "") then {
            private _s = getArray (configFile >> "CfgSoundShaders" >> _x >> "samples");
            if (count _s > 0) then { _out = [_s select 0] call bridge_fnc_sndFile; };
        };
    } forEach getArray (configFile >> "CfgSoundSets" >> _set >> "soundShaders");
    _out
};

// firing sound of a CfgWeapons class: its first fire mode's sound set, else the old sound arrays
bridge_fnc_weaponSound = {
    params ["_w"];
    private _modes = getArray (_w >> "modes");
    if (_modes isEqualTo []) then { _modes = ["this"]; };
    private _out = "";
    {
        if (_out == "") then {
            private _m = if (_x == "this") then { _w } else { _w >> _x };
            private _sets = getArray (_m >> "StandardSound" >> "soundSetShot");
            if (count _sets > 0) then { _out = [_sets select 0] call bridge_fnc_sndFromSet; };
            if (_out == "") then { _out = [getArray (_m >> "StandardSound" >> "begin1")] call bridge_fnc_sndFile; };
            if (_out == "") then { _out = [getArray (_m >> "sound")] call bridge_fnc_sndFile; };
        };
    } forEach _modes;
    _out
};

// The sound of the weapon that fires _ammo (launch or gunshot). Searches magazines, then weapons,
// once per ammo; slow the first time, so call it from scheduled code (spawn).
bridge_fnc_launchSound = {
    params ["_ammo"];
    private _key = "L:" + _ammo;
    if (_key in bridge_sndCache) exitWith { bridge_sndCache get _key };
    private _out = (bridge_cfg getOrDefault ["snd_launch", createHashMap]) getOrDefault [_ammo, ""];
    if (_out == "") then {
        private _mags = (format ["getText (_x >> 'ammo') == %1", str _ammo] configClasses (configFile >> "CfgMagazines")) apply { configName _x };
        if (count _mags > 0) then {
            private _ws = format ["((getArray (_x >> 'magazines')) findIf { _x in %1 }) >= 0", str _mags] configClasses (configFile >> "CfgWeapons");
            { if (_out == "") then { _out = [_x] call bridge_fnc_weaponSound; }; } forEach _ws;
        };
    };
    bridge_sndCache set [_key, _out];
    if (_out == "") then { diag_log text format ["[BRG]|%1|SOUND_MISSING|ammo=%2;what=launch", time toFixed 2, _ammo]; };
    _out
};

// the ammo's own flight sound and how far it carries
bridge_fnc_flySound = {
    params ["_ammo"];
    private _key = "F:" + _ammo;
    if (_key in bridge_sndCache) exitWith { bridge_sndCache get _key };
    private _c = configFile >> "CfgAmmo" >> _ammo;
    private _a = getArray (_c >> "soundFly");
    if (count _a == 0) then { _a = getArray (_c >> "soundEngine"); };
    private _d = _a param [3, 1500];
    if !(_d isEqualType 0) then { _d = 1500; };
    private _out = [[_a] call bridge_fnc_sndFile, _d];
    bridge_sndCache set [_key, _out];
    _out
};

// Play _file at _posASL on this machine only, after the time sound needs to get here from when
// it was made (_t0, game time). _dist: farthest it can be heard (0 = no limit).
bridge_fnc_playAt = {
    params ["_file", "_posASL", ["_vol", 1], ["_dist", 4000], ["_t0", time]];
    if (!hasInterface || { _file == "" }) exitWith {};
    [_file, _posASL, _vol, _dist, _t0] spawn {
        params ["_file", "_pos", "_vol", "_dist", "_t0"];
        private _ear = AGLToASL (positionCameraToWorld [0, 0, 0]);
        private _d = _ear distance _pos;
        if (_dist > 0 && { _d > _dist }) exitWith {};
        if (bridge_cfg getOrDefault ["snd_delay", true]) then { sleep ([_d, _t0, time] call bridge_fnc_sndWait); };
        playSound3D [_file, objNull, false, _pos, _vol, 1, _dist, 0, true];
    };
};

// launch / gunshot sound for _ammo at _posASL, looked up in the background
bridge_fnc_playLaunch = {
    params ["_ammo", "_posASL", ["_vol", 2], ["_dist", 6000]];
    if (!hasInterface) exitWith {};
    private _t0 = time;
    [_ammo, _posASL, _vol, _dist, _t0] spawn {
        params ["_ammo", "_pos", "_vol", "_dist", "_t0"];
        [[_ammo] call bridge_fnc_launchSound, _pos, _vol, _dist, _t0] call bridge_fnc_playAt;
    };
};

// ------------------------------------------------------------------ mirrored units: what each one is (needs the game)

// blue / red as the DCS pilot should see it; "" = not mirrored (civilians, unless unit_civ)
bridge_fnc_unitSide = {
    params ["_u"];
    private _s = side group _u;
    switch (true) do {
        case (_s == west): { "blue" };
        case (_s == civilian): { ["", "red"] select (bridge_cfg getOrDefault ["unit_civ", false]) };
        case ((west getFriend _s) >= 0.6): { "blue" };
        default { "red" };
    }
};

// what kind of DCS unit stands in for it (bridge_ms.lua UNIT_TYPES)
bridge_fnc_unitKind = {
    params ["_u"];
    private _k = _u getVariable ["bridge_kind", ""];
    if (_k != "") exitWith { _k };
    _k = switch (true) do {
        case (_u isKindOf "Man"): {
            private _sec = secondaryWeapon _u;
            if (_sec != "") then {
                private _mag = (getArray (configFile >> "CfgWeapons" >> _sec >> "magazines")) param [0, ""];
                private _ammo = getText (configFile >> "CfgMagazines" >> _mag >> "ammo");
                ["inf_at", "sam_manpads"] select (getNumber (configFile >> "CfgAmmo" >> _ammo >> "airLock") > 0)
            } else {
                ["inf_rifle", "inf_mg"] select ((toLower getText (configFile >> "CfgWeapons" >> (primaryWeapon _u) >> "cursor")) == "mg")
            }
        };
        case (_u isKindOf "StaticWeapon"): { "inf_mg" };
        case (_u isKindOf "Tank"): { ["tank", "ifv"] select (getNumber (configOf _u >> "transportSoldier") > 0) };
        case (_u isKindOf "Wheeled_APC_F"): { "apc" };
        case (_u isKindOf "Truck_F"): { "truck" };
        default { "car" };
    };
    _u setVariable ["bridge_kind", _k];
    _k
};

// ------------------------------------------------------------------ weapons in flight (every screen)

// server -> everyone: a DCS weapon left the aircraft
bridge_fnc_visShot = {
    params ["_id", "_ammo", "_cat", "_posASL", ["_vel", [0, 0, 0]]];
    if (!hasInterface) exitWith {};
    if (_id in bridge_vis) then { [_id] call bridge_fnc_visEnd; };
    private _cfg = configFile >> "CfgAmmo" >> _ammo;
    private _model = [getText (_cfg >> "model")] call bridge_fnc_modelFile;
    private _obj = objNull;
    if (_model != "") then { _obj = createSimpleObject [_model, _posASL, true]; };
    private _motor = getNumber (_cfg >> "thrustTime");
    if (_motor <= 0) then { _motor = [0, 2] select (_cat in ["missile", "rocket"]); };
    private _light = objNull;
    if (_motor > 0 && { !isNull _obj }) then {
        _light = "#lightpoint" createVehicleLocal (ASLToAGL _posASL);
        _light setLightColor [1, 0.65, 0.35];
        _light setLightAmbient [1, 0.5, 0.2];
        _light setLightBrightness 1.5;
        _light lightAttachObject [_obj, [0, -1, 0]];
    };
    // [object, light, last pos, last vel, received, launched, motor s, category, fly sound, next fly sound]
    bridge_vis set [_id, [_obj, _light, _posASL, _vel, time, time, _motor, _cat, [_ammo] call bridge_fnc_flySound, time + 0.5]];
    [_ammo, _posASL] call bridge_fnc_playLaunch;
};

bridge_fnc_visPos = {
    params ["_id", "_posASL", "_vel"];
    private _e = bridge_vis getOrDefault [_id, []];
    if (_e isEqualTo []) exitWith {};
    _e set [2, _posASL]; _e set [3, _vel]; _e set [4, time];
};

bridge_fnc_visEnd = {
    params ["_id"];
    private _e = bridge_vis getOrDefault [_id, []];
    if (_e isEqualTo []) exitWith {};
    deleteVehicle (_e select 1);
    deleteVehicle (_e select 0);
    bridge_vis deleteAt _id;
};

if (hasInterface) then {
    addMissionEventHandler ["EachFrame", {
        if (count bridge_vis == 0) exitWith {};
        private _gone = [];
        {
            private _e = _y;
            _e params ["_obj", "_light", "_p", "_v", "_rx", "_t0", "_motor", "_cat", "_fly", "_nextFly"];
            if (time - _rx > 5) then { _gone pushBack _x; };          // track lost: DCS never said where it went
            private _pos = [_p, _v, time - _rx, _cat] call bridge_fnc_visExtrap;
            if (!isNull _obj) then {
                _obj setPosWorld _pos;
                if (vectorMagnitude _v > 1) then {
                    private _d = vectorNormalized _v;
                    private _side = _d vectorCrossProduct [0, 0, 1];
                    if (vectorMagnitude _side < 0.001) then { _side = [1, 0, 0]; };
                    _obj setVectorDirAndUp [_d, vectorNormalized (_side vectorCrossProduct _d)];
                };
            };
            if ((time - _t0) < _motor) then {
                if (!isNull _obj) then {
                    drop [["\A3\data_f\ParticleEffects\Universal\Universal", 16, 7, 48, 1], "", "Billboard", 1, 2.5 + random 1.5,
                        [0, -1.5, 0], [0, 0, 0.3], 0, 1.275, 1, 0.1, [0.6, 2.5, 5], [[0.85, 0.85, 0.85, 0.55], [0.9, 0.9, 0.9, 0.25], [1, 1, 1, 0]],
                        [0], 0.2, 0.15, "", "", _obj];
                };
            } else {
                if (!isNull _light) then { deleteVehicle _light; _e set [1, objNull]; };
            };
            _fly params ["_file", "_dist"];
            if (_file != "" && { time >= _nextFly }) then {
                [_file, _pos, 1, _dist, time] call bridge_fnc_playAt;
                _e set [9, time + (bridge_cfg getOrDefault ["snd_fly_every", 1])];
            };
        } forEach bridge_vis;
        { [_x] call bridge_fnc_visEnd; } forEach _gone;
    }];

    // gun sound at the stand-in aircraft while DCS's gun is firing (bridge_gunOn is published by the server)
    [] spawn {
        while { true } do {
            private _src = missionNamespace getVariable ["bridge_proxy", objNull];
            if (isNull _src) then { _src = missionNamespace getVariable ["bridge_shadowJet", objNull]; };
            if (!isNil "bridge_gunOn" && { bridge_gunOn } && { !isNull _src } && { !isNil "bridge_gunAmmo" }) then {
                [bridge_gunAmmo, getPosASL _src, 2, 5000] call bridge_fnc_playLaunch;
                sleep (1 / ([bridge_cfg get "gun_rate", bridge_cfg getOrDefault ["turret_rate", 10.4]] select (missionNamespace getVariable ["bridge_gunTurret", false])));
            } else {
                sleep 0.05;
            };
        };
    };
};

// ------------------------------------------------------------------ shadow aircraft hits (every machine)
// HitPart fires only on the shooter's machine, so every machine adds it (bridge_init remoteExecs this
// with the shadow as JIP id). One report per projectile, sent to the server.
bridge_fnc_shadowEH = {
    params ["_v"];
    if (isNull _v || { _v getVariable ["bridge_hitEH", false] }) exitWith {};
    _v setVariable ["bridge_hitEH", true];
    _v addEventHandler ["HitPart", {
        ((_this select 0) select 0) params ["_target", "_shooter", "_proj", "_pos", "_vel", "_sel", "_ammo", "_vec", "_rad", "_surf", "_direct"];
        if (!isNull _proj && { _proj getVariable ["bridge_hitSent", false] }) exitWith {};
        if (!isNull _proj) then { _proj setVariable ["bridge_hitSent", true]; };
        _ammo params [["_hit", 0], ["_ind", 0], ["_rng", 0], ["_exp", 0], ["_cls", ""]];
        if (_cls isEqualType objNull) then { _cls = typeOf _cls; };
        private _off = [_target worldToModel (ASLToAGL _pos)] call bridge_fnc_modelToBody;
        [_off, _cls, _hit, _ind, _rng, _exp, _direct, typeOf _shooter] remoteExecCall ["bridge_fnc_shadowHit", 2];
    }];
};
