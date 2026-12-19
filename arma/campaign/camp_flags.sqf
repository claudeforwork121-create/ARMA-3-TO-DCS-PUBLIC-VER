/*
    camp_flags.sqf  -  what the mainline operations' "flag" unlocks actually do. Loaded by camp_init.sqf.

      partisans       (op5)  FOB box: "Request partisan fireteam": 4 local fighters join your group.
                             20 min cooldown; they don't carry over between sessions.
      forward_supply  (op6)  FOB box: "Set up forward supply point here" drops a crate where you stand
                             (within 3 km of the FOB) with the FOB arsenal. One at a time; moving it replaces it.
      supply_helo     (op11) Main box: "Haul by helicopter" sends a crate with an AI helicopter. It lands at
                             the FOB and drops it. If it's shot down, the crate is lost (rebuild timer).
      ew              (op9)  Every 10 min an intercept marks enemy groups within 3 km of the FOB on your map
                             for 2 min.
    UNTESTED IN GAME.
*/

camp_fnc_hasFlag = { params ["_f"]; _f in (camp_state getOrDefault ["flags", []]) };

// ------------------------------------------------------------ partisans
camp_fnc_partisans = {
    // server; _caller = requesting player
    params ["_caller"];
    if !(["partisans"] call camp_fnc_hasFlag) exitWith {};
    private _left = ["partisans"] call camp_fnc_rebuildLeft;
    if (_left > 0) exitWith { format ["The partisans need %1 more minutes.", _left] remoteExec ["hint", owner _caller] };
    private _cls = [
        ["kw:partisan", "rhsgref_nat_commander", "I_G_Soldier_SL_F"],
        ["rhsgref_nat_machinegunner", "I_G_Soldier_AR_F"],
        ["rhsgref_nat_grenadier_rpg", "I_G_Soldier_LAT_F"],
        ["rhsgref_nat_rifleman_akms", "I_G_Soldier_F"]
    ] apply { [_x, "Man"] call camp_fnc_pick };
    private _fob = call camp_fnc_fob;
    private _g = group _caller;
    {
        if (_x != "") then {
            private _u = (createGroup [call camp_fnc_side, true]) createUnit [_x, _fob getPos [15, random 360], [], 5, "NONE"];
            [_u] joinSilent _g;
        };
    } forEach _cls;
    (camp_state get "rebuild") pushBack ["partisans", (call camp_fnc_nowMin) + 20];
    call camp_fnc_save;
    ["PARTISANS", [["n", count _cls]]] call camp_fnc_log;
    "Four partisans have joined you at the FOB." remoteExec ["hint", owner _caller];
};

// ------------------------------------------------------------ forward supply point
camp_fnc_forwardSupply = {
    params ["_caller"];
    if !(["forward_supply"] call camp_fnc_hasFlag) exitWith {};
    private _fob = call camp_fnc_fob;
    if (_caller distance2D _fob > 3000) exitWith { "Too far from the FOB (3 km max)." remoteExec ["hint", owner _caller] };
    if (!isNil "camp_fwdBox" && { !isNull camp_fwdBox }) then { deleteVehicle camp_fwdBox };
    camp_fwdBox = createVehicle [camp_cfg get "crate_class", (getPosATL _caller) getPos [3, getDir _caller], [], 0, "NONE"];
    clearItemCargoGlobal camp_fwdBox; clearWeaponCargoGlobal camp_fwdBox; clearMagazineCargoGlobal camp_fwdBox; clearBackpackCargoGlobal camp_fwdBox;
    publicVariable "camp_fwdBox";
    remoteExec ["camp_fnc_setupFwdBox", 0, "camp_fwd"];
    ["FWD_SUPPLY", [["x", (getPosATL camp_fwdBox select 0) toFixed 0], ["y", (getPosATL camp_fwdBox select 1) toFixed 0]]] call camp_fnc_log;
};
camp_fnc_setupFwdBox = {
    if (!hasInterface || { isNil "camp_fwdBox" } || { isNull camp_fwdBox } || { isNil "ace_arsenal_fnc_initBox" }) exitWith {};
    // runs from the JIP queue and again from the action setup: only once per crate
    if (!isNil "camp_fwdBoxDone" && { camp_fwdBoxDone isEqualTo camp_fwdBox }) exitWith {};
    [camp_fwdBox, call camp_fnc_fobItems, false] call ace_arsenal_fnc_initBox;
    camp_fwdBoxDone = camp_fwdBox;
};

// ------------------------------------------------------------ supply helicopter
camp_fnc_helo = {
    // server: crate by AI helicopter, Main -> FOB
    params ["_cat", "_items", "_caller"];
    if !(["supply_helo"] call camp_fnc_hasFlag) exitWith {};
    private _key = "crate:" + _cat;
    private _left = [_key] call camp_fnc_rebuildLeft;
    if (_left > 0) exitWith { format ["Main is still rebuilding that crate: %1 min.", _left] remoteExec ["hint", owner _caller] };
    if (_items isEqualTo []) exitWith { "Nothing above standard issue in that category yet." remoteExec ["hint", owner _caller] };
    private _hcls = [["kw:mh-60", "kw:uh-60", "kw:ch-47", "B_Heli_Transport_01_F", "I_Heli_Transport_02_F"], "Helicopter"] call camp_fnc_pick;
    private _main = call camp_fnc_main;
    private _fob = call camp_fnc_fob;
    if (_hcls == "" || { _main isEqualTo [] } || { _fob isEqualTo [] }) exitWith { "No helicopter available." remoteExec ["hint", owner _caller] };
    private _h = createVehicle [_hcls, _main getPos [80, random 360], [], 0, "FLY"];
    (call camp_fnc_side) createVehicleCrew _h;
    private _g = group driver _h;
    _g setBehaviour "CARELESS"; _g setCombatMode "BLUE";
    _h flyInHeight 120;
    private _c = createVehicle [camp_cfg get "crate_class", [0, 0, 0], [], 0, "NONE"];
    clearItemCargoGlobal _c; clearWeaponCargoGlobal _c; clearMagazineCargoGlobal _c; clearBackpackCargoGlobal _c;
    _c attachTo [_h, [0, 0, -4]];
    [_c, _key, "crate", _items] spawn camp_fnc_track;   // registers it once it's inside the FOB and still
    _h addEventHandler ["Killed", { params ["_h"]; { if (_x isKindOf "ReammoBox_F" || { _x isKindOf "ThingX" }) then { _x setDamage 1 } } forEach attachedObjects _h }];
    ["HELO_OUT", [["key", _key], ["class", _hcls]]] call camp_fnc_log;
    "Supply helicopter is lifting off from Main." remoteExec ["hint", 0];
    [_h, _c, _fob, _main] spawn {
        params ["_h", "_c", "_fob", "_main"];
        private _lz = _fob findEmptyPosition [30, 200, "Land_HelipadEmpty_F"];
        if (_lz isEqualTo []) then { _lz = _fob getPos [60, random 360] };
        private _pad = createVehicle ["Land_HelipadEmpty_F", _lz, [], 0, "CAN_COLLIDE"];
        (group driver _h) move _lz;
        waitUntil { sleep 2; !alive _h || { _h distance2D _lz < 300 } };
        if (!alive _h) exitWith { deleteVehicle _pad };
        _h land "LAND";
        waitUntil { sleep 1; !alive _h || { (getPosATL _h select 2) < 6 } };
        if (!alive _h) exitWith { deleteVehicle _pad };
        detach _c;
        _c setPosATL ((getPosATL _h) getPos [12, getDir _h + 90]);
        sleep 8;
        (group driver _h) move _main;
        _h flyInHeight 120;
        sleep 120;
        if (alive _h) then { { deleteVehicle _x } forEach crew _h; deleteVehicle _h };
        deleteVehicle _pad;
    };
};

// ------------------------------------------------------------ EW intercepts
camp_fnc_ewLoop = {
    while { true } do {
        sleep 600;
        if (["ew"] call camp_fnc_hasFlag) then {
            private _fob = call camp_fnc_fob;
            if (_fob isNotEqualTo []) then {
                private _groups = allGroups select {
                    ((call camp_fnc_side) getFriend (side _x)) < 0.6 && { side _x != civilian } && { alive leader _x } && { (leader _x) distance2D _fob < 3000 }
                };
                private _mk = [];
                {
                    private _m = createMarker [format ["camp_ew_%1_%2", _forEachIndex, round time], getPosATL leader _x];
                    _m setMarkerTypeLocal (["o_inf", "o_mech_inf"] select (!isNull objectParent leader _x));
                    _m setMarkerColorLocal "ColorOPFOR";
                    _m setMarkerText "EW";
                    _mk pushBack _m;
                } forEach _groups;
                ["EW", [["groups", count _groups]]] call camp_fnc_log;
                if (_mk isNotEqualTo []) then { format ["EW intercept: %1 enemy groups near the FOB marked for 2 minutes.", count _mk] remoteExec ["hint", 0] };
                sleep 120;
                { deleteMarker _x } forEach _mk;
            };
        };
    };
};

// ------------------------------------------------------------ actions (clients)
camp_fnc_flagActions = {
    if (!hasInterface) exitWith {};
    waitUntil { !isNil "camp_state" };
    // the forward crate is placed from the player's own action menu, anywhere within 3 km
    player addAction ["<t color='#9fe870'>Set up forward supply point here</t>", { player setVariable ["camp_wantFwd", false]; [player] remoteExec ["camp_fnc_forwardSupply", 2] }, nil, 0.3, false, true, "",
        "player getVariable ['camp_wantFwd', false] && { 'forward_supply' in (camp_state getOrDefault ['flags', []]) }"];
    if (!isNil "camp_fwdBox") then { call camp_fnc_setupFwdBox };
    // Under Antistasi the server makes the boxes later (after the HQ is placed, after "Establish Main here"),
    // and a box can be replaced, so keep looking and add the actions once per box object.
    private _doneFob = objNull;
    private _doneMain = objNull;
    while { true } do {
        private _fob = missionNamespace getVariable ["camp_fob_box", objNull];
        if (!isNull _fob && { _fob isNotEqualTo _doneFob }) then {
            _fob addAction ["<t color='#9fe870'>Request partisan fireteam</t>", { [player] remoteExec ["camp_fnc_partisans", 2] }, nil, 1.1, false, true, "",
                "'partisans' in (camp_state getOrDefault ['flags', []])", 5];
            _fob addAction ["<t color='#9fe870'>Forward supply point: drop a crate where you stand (next use)</t>", { player setVariable ["camp_wantFwd", true] }, nil, 1.0, false, true, "",
                "'forward_supply' in (camp_state getOrDefault ['flags', []])", 5];
            _doneFob = _fob;
        };
        private _main = missionNamespace getVariable ["camp_main_box", objNull];
        if (!isNull _main && { _main isNotEqualTo _doneMain } && { !isNil "PROG_cat" }) then {
            {
                _main addAction [format ["<t color='#7fd3ff'>Haul by helicopter: %1 crate</t>", _x select 1],
                    { params ["", "", "", "_cat"]; [_cat, [_cat] call camp_fnc_earnedIn, player] remoteExec ["camp_fnc_helo", 2] },
                    _x select 0, 1.0, false, true, "", "'supply_helo' in (camp_state getOrDefault ['flags', []])", 5];
            } forEach (PROG_cat get "categories");
            _doneMain = _main;
        };
        sleep 5;
    };
};

if (isServer && { isNil "camp_ewStarted" }) then { camp_ewStarted = true; [] spawn camp_fnc_ewLoop };
if (hasInterface) then { [] spawn camp_fnc_flagActions };
