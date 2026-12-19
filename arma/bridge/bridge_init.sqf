/*
    bridge_init.sqf  -  Arma side of the DCS-Arma bridge, Phase 1 (design doc section 7)

    Setup:
      1. Load the @bridge mod (bridge_x64.dll built from extension/; BattlEye off).
      2. Copy config/transform.json and config/weapon_map.json into <mission>\bridge\.
      3. In init.sqf (runs on server and clients):
             [] execVM "bridge\bridge_init.sqf";
         Load it before the scenario so SCN logging finds bridge_fnc_notice.

    Server: starts the extension, receives DCS messages, spawns impacts and gun
    rounds, runs the optional AA shadow jet, sends the JTAC's laser / IR / smoke /
    notices to DCS, and writes [BRG] lines for tools/score.py.
    Every machine with a screen: draws the smoothed proxy jet.

    Untested in game: written while the PC was away. Phase 0 Tests 4-7 decide
    the settings marked VERIFY.
*/

// ------------------------------------------------------------------ settings
if (isNil "bridge_cfg") then {
    bridge_cfg = createHashMapFromArray [
        ["listen", 49500], ["dcs_host", "127.0.0.1"], ["dcs_port", 49501],
        ["proxy_class", "B_Plane_CAS_01_dynamicLoadout_F"],   // what the jet looks like in Arma
        ["shadow", true],                                     // AA shadow jet (Test 5): VERIFY lockable
        ["shadow_class", "B_Plane_CAS_01_dynamicLoadout_F"],
        ["gun_rate", 13],                                     // spawned rounds per second (design 7.2)
        ["gun_spread_mil", 5],
        ["gun_ammo", "B_30mm_HE"],                            // used when weapon_map gives the fallback for the gun
        ["laser_hz", 5],
        ["strobe_classes", ["ACE_IR_Strobe_Effect"]],         // attached-object classes that count as a lit strobe (ACE attach creates this class and attaches it to the unit)
        ["smooth_tc", 0.08]
    ];
};

bridge_fnc_orient = {
    params ["_h", "_p", "_b"];
    private _dir   = [(sin _h) * (cos _p), (cos _h) * (cos _p), sin _p];
    private _up0   = [-(sin _h) * (sin _p), -(cos _h) * (sin _p), cos _p];
    private _right = [cos _h, -(sin _h), 0];
    private _up    = (_up0 vectorMultiply (cos _b)) vectorAdd (_right vectorMultiply (sin _b));
    [_dir, _up]
};

// predicted ASL position of the jet now, from a state array
bridge_fnc_predict = {
    params ["_st", "_age"];
    _st params ["_seq", "_x", "_y", "_agl", "_h", "_p", "_b", "_vel"];
    private _pos = [_x, _y, 0];
    _pos set [2, (getTerrainHeightASL _pos) + _agl];
    _pos vectorAdd (_vel vectorMultiply _age)
};

// ------------------------------------------------------------------ server
if (isServer) then {
    bridge_log = {
        params ["_ev", ["_kv", []]];
        private _parts = _kv apply { format ["%1=%2", _x select 0, _x select 1] };
        diag_log text format ["[BRG]|%1|%2|%3", time toFixed 2, _ev, _parts joinString ";"];
    };

    private _ver = ("bridge" callExtension ["version", []]) select 0;
    if (_ver == "") exitWith { diag_log "[BRG] bridge extension not loaded (check @bridge, BattlEye off)"; };
    private _r = ("bridge" callExtension ["init", [getMissionPath "", bridge_cfg get "listen", bridge_cfg get "dcs_host", bridge_cfg get "dcs_port"]]) select 0;
    ["INIT", [["ver", _ver], ["result", _r]]] call bridge_log;

    bridge_jetState = [];
    bridge_dcsOffset = 1e9;      // min (local time - DCS ts): clock offset + best latency
    bridge_lastPv = 0;
    bridge_gunOn = false;
    bridge_gunAmmo = bridge_cfg get "gun_ammo";
    bridge_lastJetLog = 0;

    // a JSON string literal: quotes and backslashes escaped, control characters made spaces
    // (a callsign, player name or notice text with a " in it would otherwise break the whole message)
    bridge_fnc_jsonStr = {
        params ["_s"];
        private _o = [34];
        { if (_x == 34 || { _x == 92 }) then { _o pushBack 92; _o pushBack _x } else { _o pushBack ([_x, 32] select (_x < 32)) } } forEach toArray _s;
        _o pushBack 34;
        toString _o
    };
    bridge_fnc_send = {
        params ["_hash"];
        private _pairs = [];
        { _pairs pushBack format ["%1:%2", [_x] call bridge_fnc_jsonStr, if (_y isEqualType "") then { [_y] call bridge_fnc_jsonStr } else { str _y }] } forEach _hash;
        private _json = "{" + (_pairs joinString ",") + "}";
        ("bridge" callExtension ["send", [_json]]) select 0
    };

    // used by scenario_run.sqf (rtb inject) and anything else that wants to tell the pilot
    bridge_fnc_notice = {
        params ["_text"];
        [createHashMapFromArray [["t", "notice"], ["text", _text]]] call bridge_fnc_send;
    };

    bridge_fnc_spawnImpact = {
        params ["_ammo", "_x", "_y"];
        private _p = [_x, _y, 0];
        _p set [2, (getTerrainHeightASL _p) + 5];
        private _o = createVehicle [_ammo, ASLToAGL _p, [], 0, "CAN_COLLIDE"];
        _o setPosASL _p;
        _o setVelocity [0, 0, -50];
        if (!isNull bridge_shadowJet) then { _o setShotParents [bridge_shadowJet, driver bridge_shadowJet]; };
        _o
    };

    bridge_shadowJet = objNull;
    // weapon_map "arma" may list candidates split by | ; the first that exists in the
    // loaded mods wins. A CfgMagazines name stands in for its ammo class. "kw:<text>"
    // searches every loaded CfgAmmo name for <text> (case and _ ignored; shortest name wins),
    // so a mod's real class is found without knowing it in advance. Nothing found:
    // use the fallback and log AMMO_MISSING once, so a wrong name never spawns nothing.
    bridge_ammoCache = createHashMap;
    bridge_fnc_ammoKw = {
        params ["_kw"];
        private _k = toLower ((_kw splitString "_- ") joinString "");
        private _hits = ("true" configClasses (configFile >> "CfgAmmo")) select {
            ((toLower ((configName _x splitString "_- ") joinString "")) find _k) >= 0
        } apply { configName _x };
        if (_hits isEqualTo []) exitWith { "" };
        ([_hits, [], { count _x }, "ASCEND"] call BIS_fnc_sortBy) select 0
    };
    bridge_fnc_resolveAmmo = {
        params ["_spec", ["_fallback", "Bo_Mk82"]];
        private _done = bridge_ammoCache getOrDefault [_spec, ""];
        if (_done != "") exitWith { _done };
        private _res = "";
        {
            if (_res == "") then {
                if (_x select [0, 3] == "kw:") exitWith { _res = [_x select [3]] call bridge_fnc_ammoKw; if (_res != "") then { ["AMMO_KW", [["kw", _x], ["found", _res]]] call bridge_log } };
                if (isClass (configFile >> "CfgAmmo" >> _x)) then {
                    _res = _x;
                } else {
                    if (isClass (configFile >> "CfgMagazines" >> _x)) then {
                        private _a = getText (configFile >> "CfgMagazines" >> _x >> "ammo");
                        if (isClass (configFile >> "CfgAmmo" >> _a)) then { _res = _a; };
                    };
                };
            };
        } forEach (_spec splitString "|");
        if (_res == "") then {
            _res = _fallback;
            ["AMMO_MISSING", [["spec", _spec], ["using", _fallback]]] call bridge_log;
        };
        bridge_ammoCache set [_spec, _res];
        _res
    };


    addMissionEventHandler ["ExtensionCallback", {
        params ["_name", "_fn", "_data"];
        if (_name != "bridge") exitWith {};
        private _d = parseSimpleArray _data;
        switch (_fn) do {
            case "jet": {
                private _ts = _d select 8;
                bridge_dcsOffset = bridge_dcsOffset min (time - _ts);
                bridge_jetState = _d + [time];
                if (time - bridge_lastPv > 0.05) then {
                    bridge_lastPv = time;
                    publicVariable "bridge_jetState";
                };
                if (time - bridge_lastJetLog > 5) then {
                    bridge_lastJetLog = time;
                    ["JET", [["x", (_d select 1) toFixed 1], ["y", (_d select 2) toFixed 1], ["agl", (_d select 3) toFixed 0], ["hdg", (_d select 4) toFixed 0]]] call bridge_log;
                };
            };
            case "wshot": {
                _d params ["_id", "_type", "_cat", "_x", "_y", "_agl"];
                ["SHOT", [["id", _id], ["weapon", _type], ["cat", _cat], ["x", _x toFixed 1], ["y", _y toFixed 1], ["z", _agl toFixed 0]]] call bridge_log;
            };
            case "wimp": {
                _d params ["_id", "_type", "_ammo", "_x", "_y", "_red", "_mode", "_fallback"];
                ["IMPACT", [["id", _id], ["weapon", _type], ["ammo", _ammo], ["x", _x toFixed 1], ["y", _y toFixed 1], ["red", _red], ["fallback", _fallback]]] call bridge_log;
                if (_mode != "gun") then { [[_ammo] call bridge_fnc_resolveAmmo, _x, _y] call bridge_fnc_spawnImpact; };
            };
            case "gun": {
                _d params ["_on", "_type", "_ammo", "_fallback"];
                bridge_gunOn = _on;
                if (!_fallback) then { bridge_gunAmmo = [_ammo, bridge_cfg get "gun_ammo"] call bridge_fnc_resolveAmmo; };
                ["GUN", [["on", _on], ["weapon", _type], ["ammo", bridge_gunAmmo]]] call bridge_log;
            };
            case "jetdead": { ["JETDEAD", [["cause", _d select 0]]] call bridge_log; bridge_gunOn = false; };
            case "hello": { ["HELLO", [["pilot", _d select 1], ["airframe", _d select 2]]] call bridge_log; };
        };
    }];

    // gun: walk rounds onto the ground along the nose (design 7.2)
    [] spawn {
        private _gunStart = 0;
        private _impactSum = [0, 0, 0];
        private _n = 0;
        while { true } do {
            if (bridge_gunOn && { count bridge_jetState > 0 }) then {
                private _st = bridge_jetState;
                private _age = (time - (_st select 12)) max 0;
                private _from = [_st, _age] call bridge_fnc_predict;
                ([_st select 4, _st select 5, 0] call bridge_fnc_orient) params ["_dir"];
                private _to = _from vectorAdd (_dir vectorMultiply 4000);
                private _hit = terrainIntersectAtASL [_from, _to];
                if !(_hit isEqualTo [0, 0, 0]) then {
                    private _range = _from distance _hit;
                    private _sigma = _range * (bridge_cfg get "gun_spread_mil") / 1000 / 2;
                    private _p = _hit vectorAdd [random [-_sigma, 0, _sigma] * 2, random [-_sigma, 0, _sigma] * 2, 0];
                    [bridge_gunAmmo, _p select 0, _p select 1] call bridge_fnc_spawnImpact;
                    _impactSum = _impactSum vectorAdd _hit; _n = _n + 1;
                };
                if (_gunStart == 0) then { _gunStart = time; };
            } else {
                if (_n > 0) then {
                    private _c = _impactSum vectorMultiply (1 / _n);
                    ["IMPACT", [["id", "gun"], ["weapon", "GAU8_burst"], ["ammo", bridge_gunAmmo], ["x", (_c select 0) toFixed 1], ["y", (_c select 1) toFixed 1], ["rounds", _n], ["dur", (time - _gunStart) toFixed 1]]] call bridge_log;
                };
                _impactSum = [0, 0, 0]; _n = 0; _gunStart = 0;
            };
            sleep (1 / (bridge_cfg get "gun_rate"));
        };
    };

    // outbound: laser and IR spots of every player, smoke, at laser_hz
    bridge_laserOn = createHashMap;
    bridge_irOn = createHashMap;
    [] spawn {
        while { true } do {
            {
                private _u = _x;
                private _id = name _u;
                private _lt = laserTarget _u;
                if (!isNull _lt) then {
                    private _p = getPosASL _lt;
                    // ACE sets ace_laser_code (on the unit, or the vehicle it lases from) only once the code is changed;
                    // until then the laser is on ACE_DEFAULT_LASER_CODE (1111, ace_laser XEH_preInit). Without ACE: the scenario's code.
                    private _code = _u getVariable ["ace_laser_code", (vehicle _u) getVariable ["ace_laser_code",
                        missionNamespace getVariable ["ACE_DEFAULT_LASER_CODE", if (isNil "SCN_S") then { 1688 } else { SCN_S get "laser_code" }]]];
                    [createHashMapFromArray [["t", "laser"], ["id", _id], ["x", _p select 0], ["y", _p select 1], ["code", _code]]] call bridge_fnc_send;
                    bridge_laserOn set [_id, true];
                } else {
                    if (bridge_laserOn getOrDefault [_id, false]) then {
                        [createHashMapFromArray [["t", "laseroff"], ["id", _id]]] call bridge_fnc_send;
                        bridge_laserOn set [_id, false];
                    };
                };
                if (_u isIRLaserOn (currentWeapon _u)) then {
                    private _from = eyePos _u;
                    private _to = _from vectorAdd ((_u weaponDirection (currentWeapon _u)) vectorMultiply 3000);
                    private _hits = lineIntersectsSurfaces [_from, _to, _u, objNull, true, 1];
                    if (count _hits > 0) then {
                        private _p = (_hits select 0) select 0;
                        [createHashMapFromArray [["t", "ir"], ["id", _id], ["x", _p select 0], ["y", _p select 1]]] call bridge_fnc_send;
                        bridge_irOn set [_id, true];
                    };
                } else {
                    if (bridge_irOn getOrDefault [_id, false]) then {
                        [createHashMapFromArray [["t", "iroff"], ["id", _id]]] call bridge_fnc_send;
                        bridge_irOn set [_id, false];
                    };
                };
            } forEach (allPlayers - entities "HeadlessClient_F");
            sleep (1 / (bridge_cfg get "laser_hz"));
        };
    };

    // IR strobe (Volume 10 s7): the JTAC's own position marked for the pilot.
    // ON when the player has an ACE-attached strobe (class in strobe_classes) or has switched the
    // scroll-wheel strobe on. Refreshed at 1 Hz with the current position; DCS drops it after 4 s of silence.
    // Only on request, or for danger close. The scroll-wheel actions are added in the client section below.
    bridge_strobeOn = createHashMap;
    bridge_fnc_strobeMode = {
        params ["_u"];
        private _m = _u getVariable ["bridge_strobe", ""];
        if (_m == "") then {
            private _cls = bridge_cfg getOrDefault ["strobe_classes", []];
            if (((attachedObjects _u) findIf { (typeOf _x) in _cls }) >= 0) then { _m = "flash" };
        };
        _m
    };
    [] spawn {
        while { true } do {
            {
                private _u = _x;
                private _id = name _u;
                private _m = [_u] call bridge_fnc_strobeMode;
                if (alive _u && _m != "") then {
                    private _p = getPosWorld _u;
                    [createHashMapFromArray [["t", "strobe"], ["id", _id], ["x", _p select 0], ["y", _p select 1], ["mode", _m]]] call bridge_fnc_send;
                    if !(bridge_strobeOn getOrDefault [_id, false]) then {
                        bridge_strobeOn set [_id, true];
                        ["STROBE", [["id", _id], ["on", 1], ["x", (_p select 0) toFixed 1], ["y", (_p select 1) toFixed 1]]] call bridge_log;
                    };
                } else {
                    if (bridge_strobeOn getOrDefault [_id, false]) then {
                        [createHashMapFromArray [["t", "strobeoff"], ["id", _id]]] call bridge_fnc_send;
                        bridge_strobeOn set [_id, false];
                        ["STROBE", [["id", _id], ["on", 0]]] call bridge_log;
                    };
                };
            } forEach (allPlayers - entities "HeadlessClient_F");
            sleep 1;
        };
    };

    // smoke grenades and 40 mm smoke from players -> DCS smoke when they settle
    bridge_fnc_watchSmoke = {
        params ["_unit"];
        _unit addEventHandler ["Fired", {
            params ["_u", "_w", "_m", "_mode", "_ammo", "_mag", "_proj"];
            private _a = toLower _ammo;
            if ((_a find "smoke") < 0) exitWith {};
            private _color = switch (true) do {
                case ((_a find "green") > -1): { "green" };
                case ((_a find "red") > -1): { "red" };
                case ((_a find "orange") > -1): { "orange" };
                case ((_a find "blue") > -1): { "blue" };
                default { "white" };
            };
            [_proj, _color] spawn {
                params ["_proj", "_color"];
                private _last = getPosASL _proj;
                sleep 1;
                while { alive _proj && { (vectorMagnitude velocity _proj) > 0.5 } } do { _last = getPosASL _proj; sleep 0.5; };
                if (alive _proj) then { _last = getPosASL _proj; };
                [createHashMapFromArray [["t", "smoke"], ["x", _last select 0], ["y", _last select 1], ["color", _color]]] call bridge_fnc_send;
                ["SMOKE", [["color", _color], ["x", (_last select 0) toFixed 1], ["y", (_last select 1) toFixed 1]]] call bridge_log;
            };
        }];
    };
    [] spawn {
        private _done = [];
        while { true } do {
            { if !(_x in _done) then { [_x] call bridge_fnc_watchSmoke; _done pushBack _x; }; } forEach (allPlayers - entities "HeadlessClient_F");
            sleep 5;
        };
    };

    // AA shadow jet (design 7.4, Phase 0 Test 5): a real vehicle the enemy can shoot at
    if (bridge_cfg get "shadow") then {
        [] spawn {
            waitUntil { sleep 0.5; count bridge_jetState > 0 };
            private _st = bridge_jetState;
            private _grp = createGroup [west, true];
            bridge_shadowJet = createVehicle [bridge_cfg get "shadow_class", [_st select 1, _st select 2, 1000], [], 0, "FLY"];
            createVehicleCrew bridge_shadowJet;
            (crew bridge_shadowJet) joinSilent _grp;
            _grp setGroupIdGlobal ["HAWG 11"];
            { _x disableAI "ALL"; _x allowDamage false; } forEach crew bridge_shadowJet;
            bridge_shadowJet hideObjectGlobal true;           // VERIFY Test 5: still lockable when hidden?
            bridge_shadowJet addEventHandler ["HandleDamage", {
                params ["_unit", "_sel", "_dmg", "_src", "_proj"];
                if (_dmg > 0.01 && { _sel == "" }) then {
                    [createHashMapFromArray [["t", "hit"], ["weapon", _proj], ["dmg", (_dmg min 1)]]] call bridge_fnc_send;
                    ["JET_HIT", [["by", typeOf _src], ["ammo", _proj], ["dmg", _dmg toFixed 2]]] call bridge_log;
                };
                0
            }];
            ["SHADOW", [["class", typeOf bridge_shadowJet]]] call bridge_log;
            addMissionEventHandler ["EachFrame", {
                if (isNull bridge_shadowJet || { count bridge_jetState == 0 }) exitWith {};
                private _st = bridge_jetState;
                private _p = [_st, (time - (_st select 12)) max 0] call bridge_fnc_predict;
                ([_st select 4, _st select 5, _st select 6] call bridge_fnc_orient) params ["_dir", "_up"];
                bridge_shadowJet setPosASL _p;
                bridge_shadowJet setVectorDirAndUp [_dir, _up];
                bridge_shadowJet setVelocity (_st select 7);
            }];
        };
    };

    // stats to the log every 30 s
    [] spawn {
        while { true } do {
            sleep 30;
            ["STATS", [["dll", ("bridge" callExtension ["stats", []]) select 0], ["unmapped", ("bridge" callExtension ["unmapped", []]) select 0]]] call bridge_log;
        };
    };
};

// ------------------------------------------------------------------ every screen: proxy jet
if (hasInterface) then {
    bridge_proxy = objNull;
    bridge_disp = [];
    bridge_lastFrame = diag_tickTime;
    bridge_rxLocal = 0;
    bridge_rxSeq = -1;
    addMissionEventHandler ["EachFrame", {
        if (isNil "bridge_jetState" || { count bridge_jetState == 0 }) exitWith {};
        private _st = bridge_jetState;
        if ((_st select 0) != bridge_rxSeq) then { bridge_rxSeq = _st select 0; bridge_rxLocal = diag_tickTime; };
        private _dt = diag_tickTime - bridge_lastFrame;
        bridge_lastFrame = diag_tickTime;
        if (isNull bridge_proxy) then {
            bridge_proxy = (bridge_cfg get "proxy_class") createVehicleLocal [_st select 1, _st select 2, 500];
            bridge_proxy allowDamage false;
            bridge_proxy enableSimulation false;    // VERIFY (Test 4): animations with simulation off
            bridge_proxy engineOn true;
        };
        private _pred = [_st, (diag_tickTime - bridge_rxLocal) min 1] call bridge_fnc_predict;
        if (bridge_disp isEqualTo [] || { (bridge_disp distance _pred) > 500 }) then { bridge_disp = _pred; };
        private _k = 1 - exp (-_dt / (bridge_cfg get "smooth_tc"));
        bridge_disp = bridge_disp vectorAdd ((_pred vectorDiff bridge_disp) vectorMultiply _k);
        ([_st select 4, _st select 5, _st select 6] call bridge_fnc_orient) params ["_dir", "_up"];
        bridge_proxy setPosASL bridge_disp;
        bridge_proxy setVectorDirAndUp [_dir, _up];
        bridge_proxy setVelocity (_st select 7);
        bridge_proxy animateSource ["gear", 1 - (_st select 9), true];   // VERIFY source name for your proxy model
    }];

    // IR strobe scroll-wheel actions (the "virtual" strobe; works without the ACE item).
    // They set bridge_strobe on the player, which the server loop above reads.
    bridge_fnc_strobeActions = {
        params ["_u"];
        _u addAction ["<t color='#ff8800'>IR strobe ON (flash)</t>", { (_this select 0) setVariable ["bridge_strobe", "flash", true]; hint "IR strobe ON. Everyone with NVGs sees it. Off when the jet is off target."; },
            nil, 0.4, false, true, "", "(_target getVariable ['bridge_strobe', '']) == ''"];
        _u addAction ["<t color='#ff8800'>IR strobe OFF</t>", { (_this select 0) setVariable ["bridge_strobe", "", true]; hint "IR strobe OFF"; },
            nil, 0.4, false, true, "", "(_target getVariable ['bridge_strobe', '']) != ''"];
    };
    [] spawn {
        waitUntil { sleep 0.5; !isNull player };
        [player] call bridge_fnc_strobeActions;
        player addEventHandler ["Respawn", { [_this select 0] call bridge_fnc_strobeActions; }];
    };
};
