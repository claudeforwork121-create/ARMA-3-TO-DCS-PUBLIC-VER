/*
    camp_init.sqf  -  Operation Long Haul core ("docs/design/campaign.md" sections 4-6)

    Works on its own (any map, any mission) and next to Antistasi Ultimate. What it does:
      - Main (rear base) and FOB, each with its own arsenal box
          Main: everything you've unlocked (Bivouac tiers)        object camp_main_box
          FOB:  standard issue + only what was hauled in          object camp_fob_box
      - Logistics runs: at Main, request a gear crate or an unlocked vehicle; get it inside
        the FOB perimeter and it's registered there. Lost on the way = rebuild timer.
      - Dying costs the above-standard-issue kit you carried: it has to be hauled in again.
      - Mainline operations board: gates on territory held, grants unlocks, and sets what the
        AI CAS pilot may use and which ISR drone you get.
      - Saved to the host's Arma profile (CPL_CAMP_v1).

    Setup in Eden:
      1. Markers: camp_main (rear base), camp_fob (FOB; or Antistasi's HQ marker is used), optional camp_main_pad.
      2. Objects: camp_main_box and camp_fob_box (any crate).
      3. init.sqf, after progression and ai_cas:
             [] execVM "progression\prog_init.sqf";
             [] execVM "ai_cas\ai_cas_init.sqf";
             [] execVM "ai_cas\ai_cas_isr.sqf";
             [] execVM "campaign\camp_init.sqf";
      4. cba_settings.sqf (survivability) in the mission root.

    Mainline operations: camp_ops.sqf (start them from either box). Flag unlocks: camp_flags.sqf.
    Inside Antistasi Ultimate this all loads from the @long_haul mod (mod/README.md); no mission edits.
    Debug console: call camp_fnc_board;  ["op2"] call camp_fnc_completeOp;  [25] call camp_fnc_setHeld;
    Antistasi hooks were checked against Antistasi Ultimate's source (17 Dec 2026). The rest is UNTESTED IN GAME.
    UNTESTED IN GAME.
*/
#define CAMP_KEY "CPL_CAMP_v1"
if (isNil "LH_root") then { LH_root = "" };   // "" in a mission folder; "\lh\main\" from the @long_haul mod

if (isNil "camp_cfg") then {
    camp_cfg = createHashMapFromArray [
        ["fob_radius", 150],
        ["rebuild_min", 45],             // real minutes before a lost delivery can be requested again
        ["crate_class", "Box_NATO_Equip_F"],
        ["ops", [
            // id, name, gate % held, unlocks
            ["op1",  "Establish the FOB",               0,   ["isr:0", "cas:none"]],
            ["op2",  "Cut the coastal road",            5,   ["veh:kw:m1151 m2|kw:hmmwv m2|kw:technical|B_G_Offroad_01_armed_F", "veh:kw:m1151|kw:hmmwv|B_MRAP_01_F"]],
            ["op3",  "Seize the radio relay",          10,   ["cas:gun", "item:kw:prc-117|kw:prc117"]],
            ["op4",  "Raid the supply depot",          15,   ["tier:primary", "tier:optic", "gear:LH_PoleCam"]],
            ["op5",  "Free the partisans",             20,   ["flag:partisans"]],
            ["op6",  "Hold the river crossing",        25,   ["isr:1", "flag:forward_supply"]],
            ["op7",  "Take the small airfield",        30,   ["veh:kw:ah-6|kw:mh-6|kw:little bird|B_Heli_Light_01_F", "special:aviator"]],
            ["op8",  "Hunt the SAM network",           35,   ["cas:gun,lgb"]],
            ["op9",  "Seize the EW site",              45,   ["flag:ew"]],
            ["op10", "Armored push",                   55,   ["veh:kw:stryker|kw:m1126|B_APC_Wheeled_01_cannon_F", "tier:launcher"]],
            ["op11", "Take the main airbase",          65,   ["isr:2", "veh:kw:mh-60|kw:uh-60|B_Heli_Transport_01_F", "flag:supply_helo"]],
            ["op12", "Break the air defense belt",     75,   ["cas:gun,lgb,bomb"]],
            ["op13", "Build the MQ-9",                 80,   ["isr:3", "gear:LH_ThermalCam"]],
            ["op14", "Decapitation",                   90,   ["tier:all"]],
            ["op15", "Final assault on the Russian command", 100, ["flag:win"]]
        ]]
    ];
};

camp_fnc_log = {
    params ["_ev", ["_kv", []]];
    diag_log text format ["[CAMP]|%1|%2|%3", time toFixed 2, _ev, (_kv apply { format ["%1=%2", _x select 0, _x select 1] }) joinString ";"];
};

// ------------------------------------------------------------ state (server)
camp_fnc_load = {
    private _s = profileNamespace getVariable [CAMP_KEY, []];
    private _h = createHashMapFromArray [["ops", []], ["flags", []], ["fob_items", []], ["fob_vehicles", []], ["rebuild", []], ["held", 0], ["cas", "none"], ["isr", 0]];
    { _h set [_x select 0, _x select 1] } forEach _s;
    _h
};
camp_fnc_save = {
    profileNamespace setVariable [CAMP_KEY, (keys camp_state) apply { [_x, camp_state get _x] }];
    saveProfileNamespace;
    publicVariable "camp_state";
};

// ------------------------------------------------------------ positions
camp_fnc_markerPos = {
    params ["_names"];
    private _p = [];
    { if (_p isEqualTo [] && { getMarkerType _x != "" || { (getMarkerPos _x) distance2D [0,0] > 1 } }) then { _p = getMarkerPos _x } } forEach _names;
    _p
};
camp_fnc_main = {
    // a camp_main marker (Eden missions), else the spot you chose in game ("Establish Main here")
    private _p = ["camp_main"] call camp_fnc_markerPos;
    if (_p isEqualTo [] && { !isNil "camp_state" }) then { _p = +(camp_state getOrDefault ["main", []]) };
    _p
};
camp_fnc_setMain = {
    // server
    params ["_caller"];
    if ((camp_state getOrDefault ["main", []]) isNotEqualTo [] || { (["camp_main"] call camp_fnc_markerPos) isNotEqualTo [] }) exitWith {};
    camp_state set ["main", getPosATL _caller];
    call camp_fnc_save;
    call camp_fnc_ensureBoxes;
    ["MAIN_SET", [["x", (getPosATL _caller select 0) toFixed 0], ["y", (getPosATL _caller select 1) toFixed 0]]] call camp_fnc_log;
    "Main (rear base) established here. Its arsenal holds everything you've unlocked." remoteExec ["hint", 0];
};
camp_fnc_ensureBoxes = {
    // server: makes camp_main_box / camp_fob_box when the mission has none (Antistasi), keeps the FOB box at the HQ
    private _crate = "B_supplyCrate_F";
    {
        _x params ["_var", "_pos"];
        if (_pos isNotEqualTo []) then {
            private _b = missionNamespace getVariable [_var, objNull];
            if (isNull _b) then {
                private _p = _pos findEmptyPosition [6, 40, _crate];
                if (_p isEqualTo []) then { _p = _pos getPos [8, 0] };
                _b = createVehicle [_crate, _p, [], 0, "NONE"];
                clearItemCargoGlobal _b; clearWeaponCargoGlobal _b; clearMagazineCargoGlobal _b; clearBackpackCargoGlobal _b;
                _b allowDamage false;
                _b setVariable ["camp_auto", true, true];
                missionNamespace setVariable [_var, _b, true];
                ["BOX", [["var", _var]]] call camp_fnc_log;
            } else {
                if (_b getVariable ["camp_auto", false] && { _b distance2D _pos > 300 }) then { _b setPosATL (_pos getPos [8, 0]) };   // Antistasi HQ moved
            };
        };
    } forEach [["camp_fob_box", call camp_fnc_fob], ["camp_main_box", call camp_fnc_main]];
};
camp_fnc_fob = { ["camp_fob", "Synd_HQ"] call camp_fnc_markerPos };   // Synd_HQ = Antistasi's HQ marker (checked in Ultimate's source)
camp_fnc_side = { if (isNil "teamPlayer") then { west } else { teamPlayer } };     // Antistasi rebels are independent
camp_fnc_enemySide = { if (isNil "Occupants") then { east } else { Occupants } }; // Antistasi occupants are west even with a Russian template

// ------------------------------------------------------------ territory
camp_fnc_held = {
    // Antistasi Ultimate: share of the capturable zones the rebels own, weighted (airfields count 3,
    // military bases 2, outposts / resources / factories / seaports 1; roadblocks and towns don't count).
    // Names checked against Antistasi Ultimate's source, 17 Dec 2026: airportsX, milbases, outposts,
    // resourcesX, factories, seaports (fn_initZones.sqf); sidesX getVariable [marker, sideUnknown];
    // teamPlayer (fn_initVarCommon.sqf).
    if (!isNil "sidesX" && { !isNil "teamPlayer" } && { !isNil "airportsX" }) exitWith {
        private _tot = 0; private _own = 0;
        {
            _x params ["_list", "_w"];
            { _tot = _tot + _w; if ((sidesX getVariable [_x, sideUnknown]) == teamPlayer) then { _own = _own + _w } } forEach _list;
        } forEach [[airportsX, 3], [milbases, 2], [outposts, 1], [resourcesX, 1], [factories, 1], [seaports, 1]];
        if (_tot == 0) then { camp_state get "held" } else { round (100 * _own / _tot) }
    };
    camp_state get "held"
};
camp_fnc_setHeld = { params ["_pct"]; camp_state set ["held", _pct]; call camp_fnc_save; ["HELD", [["pct", _pct]]] call camp_fnc_log };

// ------------------------------------------------------------ unlock helpers
camp_fnc_findVeh = {
    params ["_spec"];
    private _f = "";
    {
        if (_f != "") exitWith {};
        if (_x select [0, 3] == "kw:") then {
            private _kw = toLower (_x select [3]);
            { if (_f == "" && { getNumber (_x >> "scope") == 2 } && { getNumber (_x >> "side") in [1, 2] } && { (configName _x) isKindOf "AllVehicles" }
                  && { ((toLower (getText (_x >> "displayName") + " " + configName _x)) find _kw) >= 0 }) then { _f = configName _x } } forEach ("true" configClasses (configFile >> "CfgVehicles"));
        } else { if (isClass (configFile >> "CfgVehicles" >> _x)) then { _f = _x } };
    } forEach (_spec splitString "|");
    _f
};

camp_fnc_unlockedVehicles = {
    private _out = [];
    {
        _x params ["_id", "_name", "_gate", "_un"];
        if (_id in (camp_state get "ops")) then {
            { if (_x select [0, 4] == "veh:") then { private _c = [_x select [4]] call camp_fnc_findVeh; if (_c != "") then { _out pushBackUnique _c } } } forEach _un;
        };
    } forEach (camp_cfg get "ops");
    _out
};

camp_fnc_applyUnlocks = {
    // pushes campaign state into the AI CAS pilot and the ISR ladder
    private _cas = camp_state get "cas";
    aicas_allowed = if (_cas == "none") then { [] } else { _cas splitString "," };
    publicVariable "aicas_allowed";
};

camp_fnc_completeOp = {
    params ["_id", ["_force", false]];
    private _row = (camp_cfg get "ops") select { (_x select 0) == _id };
    if (_row isEqualTo []) exitWith { ["UNKNOWN_OP", [["id", _id]]] call camp_fnc_log; false };
    (_row select 0) params ["", "_name", "_gate", "_un"];
    if (_id in (camp_state get "ops")) exitWith { false };
    private _held = call camp_fnc_held;
    if (!_force && { _held < _gate }) exitWith {
        format ["%1 needs %2%% of the map held (now %3%%).", _name, _gate, _held] remoteExec ["hint", 0];
        false
    };
    (camp_state get "ops") pushBack _id;
    if (!isNil "camp_fnc_earnSave") then { call camp_fnc_earnSave };
    if (!isNil "camp_fnc_storeWounds") then { { [_x] call camp_fnc_storeWounds } forEach allPlayers };
    {
        private _u = _x;
        switch (true) do {
            case (_u select [0, 4] == "cas:"): { camp_state set ["cas", _u select [4]] };
            case (_u select [0, 4] == "isr:"): { camp_state set ["isr", (parseNumber (_u select [4])) max (camp_state get "isr")] };
            case (_u select [0, 5] == "flag:"): { (camp_state get "flags") pushBackUnique (_u select [5]) };
            case (_u select [0, 5] == "gear:"): { (camp_state get "fob_items") pushBackUnique (_u select [5]) };   // straight into the FOB pool
            case (_u select [0, 5] == "tier:"): {
                // tier jumps go through Bivouac on each player's own profile
                [_u select [5]] remoteExec ["camp_fnc_tierJumpLocal", allPlayers - entities "HeadlessClient_F"];
            };
            case (_u select [0, 8] == "special:"): { [_u select [8]] remoteExec ["camp_fnc_specialLocal", allPlayers - entities "HeadlessClient_F"] };
        };
    } forEach _un;
    call camp_fnc_applyUnlocks;
    call camp_fnc_save;
    ["OP_DONE", [["id", _id], ["held", _held], ["unlocks", _un joinString ","]]] call camp_fnc_log;
    format ["<t size='1.3'>%1 complete</t><br/>Unlocked: %2<br/>New vehicles are requested at Main.", _name, _un joinString ", "] remoteExec ["camp_fnc_hintLocal", 0];
    true
};

camp_fnc_hintLocal = { hint parseText _this };

camp_fnc_tierJumpLocal = {
    params ["_cat"];
    if (isNil "PROG_fnc_load") exitWith {};
    private _s = call PROG_fnc_load;
    private _cats = if (_cat == "all") then { (PROG_cat get "categories") apply { _x select 0 } } else { [_cat] };
    {
        private _row = [_x] call PROG_fnc_catRow;
        if (count _row > 0) then {
            private _new = if (_cat == "all") then { _row select 3 } else { (([_s, _x] call PROG_fnc_level) + 1) min (_row select 3) };
            (_s get "levels") set [_x, _new];
        };
    } forEach _cats;
    [_s] call PROG_fnc_save;
    if (!isNil "camp_main_box") then { [camp_main_box] call PROG_fnc_setupBox };
};
camp_fnc_specialLocal = {
    params ["_id"];
    if (isNil "PROG_fnc_load") exitWith {};
    private _s = call PROG_fnc_load;
    { if ((_x find _id) >= 0) then { (_s get "specials") pushBackUnique _x } } forEach keys (PROG_cat get "specials");
    [_s] call PROG_fnc_save;
};

// ------------------------------------------------------------ the operations board
camp_fnc_board = {
    private _held = call camp_fnc_held;
    private _L = [format ["<t size='1.3'>Operation Long Haul</t><br/>Map held: %1%%", _held], ""];
    {
        _x params ["_id", "_name", "_gate"];
        private _st = switch (true) do {
            case (_id in (camp_state get "ops")): { "<t color='#7fd37f'>done</t>" };
            case (_held >= _gate): { "<t color='#ffd27f'>ready</t>" };
            default { format ["<t color='#999999'>needs %1%%</t>", _gate] };
        };
        _L pushBack format ["%1. %2  %3", _forEachIndex + 1, _name, _st];
    } forEach (camp_cfg get "ops");
    _L pushBack "";
    _L pushBack format ["AI CAS allowed: %1 | ISR tier: %2", camp_state get "cas", camp_state get "isr"];
    _L pushBack format ["FOB stock: %1 gear items, %2 vehicles", count (camp_state get "fob_items"), count (camp_state get "fob_vehicles")];
    hint parseText (_L joinString "<br/>");
};

// ------------------------------------------------------------ FOB arsenal (client)
camp_fnc_fobItems = {
    // standard issue (tier 0) + hauled items. Without Bivouac: hauled items only.
    private _items = +(camp_state get "fob_items");
    if (!isNil "PROG_fnc_allowed") then {
        _items append ([createHashMapFromArray [["levels", createHashMap], ["specials", []], ["parts", []], ["assets", []]]] call PROG_fnc_allowed);
    };
    _items arrayIntersect _items
};
camp_fnc_setupFobBox = {
    if (isNil "camp_fob_box" || { isNil "ace_arsenal_fnc_initBox" }) exitWith {};
    if (!isNil "camp_fobBoxDone") then { [camp_fob_box, false] call ace_arsenal_fnc_removeBox };
    [camp_fob_box, call camp_fnc_fobItems, false] call ace_arsenal_fnc_initBox;
    camp_fobBoxDone = true;
};

// ------------------------------------------------------------ logistics (server)
camp_fnc_nowMin = { systemTime params ["_y", "_mo", "_d", "_h", "_mi"]; ((_y * 12 + _mo) * 31 + _d) * 1440 + _h * 60 + _mi };
camp_fnc_rebuildLeft = {
    params ["_key"];
    private _now = call camp_fnc_nowMin;
    camp_state set ["rebuild", (camp_state get "rebuild") select { (_x select 1) > _now }];
    private _r = (camp_state get "rebuild") select { (_x select 0) == _key };
    if (_r isEqualTo []) then { 0 } else { ((_r select 0) select 1) - _now }
};

camp_fnc_spawnPad = {
    private _pad = ["camp_main_pad"] call camp_fnc_markerPos;
    if (_pad isEqualTo []) then { _pad = (call camp_fnc_main) getPos [40, random 360] };
    private _e = _pad findEmptyPosition [0, 60, "B_Truck_01_transport_F"];
    if (_e isEqualTo []) then { _pad } else { _e }
};

camp_fnc_track = {
    // watch a delivery until it's inside the FOB perimeter or destroyed
    params ["_obj", "_key", "_kind", "_payload"];
    _obj setVariable ["camp_delivery", [_key, _kind, _payload], true];
    waitUntil {
        sleep 2;
        private _fob = call camp_fnc_fob;
        !alive _obj || { _fob isNotEqualTo [] && { _obj distance2D _fob < (camp_cfg get "fob_radius") } && { speed _obj < 3 } }
    };
    if (!alive _obj) exitWith {
        (camp_state get "rebuild") pushBack [_key, (call camp_fnc_nowMin) + (camp_cfg get "rebuild_min")];
        call camp_fnc_save;
        ["LOST_IN_TRANSIT", [["key", _key]]] call camp_fnc_log;
        format ["Delivery lost: %1. Main can send another in %2 min.", _key, camp_cfg get "rebuild_min"] remoteExec ["hint", 0];
    };
    if (_kind == "crate") then {
        { (camp_state get "fob_items") pushBackUnique _x } forEach _payload;
        deleteVehicle _obj;
    } else {
        (camp_state get "fob_vehicles") pushBack (typeOf _obj);
        _obj setVariable ["camp_fob", true, true];
    };
    call camp_fnc_save;
    remoteExec ["camp_fnc_setupFobBox", 0];
    ["DELIVERED", [["key", _key], ["kind", _kind], ["n", count _payload]]] call camp_fnc_log;
    format ["Delivered to the FOB: %1", _key] remoteExec ["hint", 0];
};

camp_fnc_requestCrate = {
    // server; _items = earned classes of one category, sent by the requesting client
    params ["_cat", "_items"];
    private _key = "crate:" + _cat;
    private _left = [_key] call camp_fnc_rebuildLeft;
    if (_left > 0) exitWith { format ["Main is still rebuilding that crate: %1 min.", _left] remoteExec ["hint", remoteExecutedOwner] };
    if (_items isEqualTo []) exitWith { "Nothing above standard issue in that category yet." remoteExec ["hint", remoteExecutedOwner] };
    private _c = createVehicle [camp_cfg get "crate_class", call camp_fnc_spawnPad, [], 0, "NONE"];
    clearItemCargoGlobal _c; clearWeaponCargoGlobal _c; clearMagazineCargoGlobal _c; clearBackpackCargoGlobal _c;
    if (!isNil "ace_cargo_fnc_setSize") then { [_c, 1] call ace_cargo_fnc_setSize };
    if (!isNil "ace_dragging_fnc_setCarryable") then { [_c, true] call ace_dragging_fnc_setCarryable };
    [_c, _key, "crate", _items] spawn camp_fnc_track;
    ["REQUEST", [["key", _key], ["n", count _items]]] call camp_fnc_log;
    format ["Crate ready at Main: %1 (%2 items). Get it inside the FOB.", _cat, count _items] remoteExec ["hint", remoteExecutedOwner];
};

camp_fnc_requestVehicle = {
    params ["_cls"];
    private _key = "veh:" + _cls;
    private _left = [_key] call camp_fnc_rebuildLeft;
    if (_left > 0) exitWith { format ["Main is still rebuilding that vehicle: %1 min.", _left] remoteExec ["hint", remoteExecutedOwner] };
    if !(_cls in (call camp_fnc_unlockedVehicles)) exitWith {};
    private _v = createVehicle [_cls, call camp_fnc_spawnPad, [], 0, "NONE"];
    [_v, _key, "vehicle", []] spawn camp_fnc_track;
    ["REQUEST", [["key", _key]]] call camp_fnc_log;
    format ["%1 ready at Main.", getText (configFile >> "CfgVehicles" >> _cls >> "displayName")] remoteExec ["hint", remoteExecutedOwner];
};

// ------------------------------------------------------------ client actions at Main
camp_fnc_earnedIn = {
    params ["_cat"];
    if (isNil "PROG_fnc_index") exitWith { [] };
    private _s = call PROG_fnc_load;
    private _lv = [_s, _cat] call PROG_fnc_level;
    ((call PROG_fnc_index) select { (_x select 1) == _cat && { (_x select 2) > 0 } && { (_x select 2) <= _lv } }) apply { _x select 0 }
};

camp_fnc_boxActions = {
    // client: actions on one box (Main or FOB), once per box
    params ["_box", "_isMain"];
    if (_isMain) then {
        if (!isNil "PROG_fnc_setupBox") then { [_box] call PROG_fnc_setupBox };
        if (!isNil "PROG_cat") then {
            {
                private _cat = _x select 0;
                _box addAction [format ["<t color='#9fe870'>Haul to FOB: %1 crate</t>", _x select 1],
                    { params ["", "", "", "_cat"]; [_cat, [_cat] call camp_fnc_earnedIn] remoteExec ["camp_fnc_requestCrate", 2] },
                    _cat, 1.2, false, true, "", "true", 5];
            } forEach (PROG_cat get "categories");
        };
        _box addAction ["<t color='#7fd3ff'>Request a vehicle</t>", {
            params ["_box"];
            private _v = call camp_fnc_unlockedVehicles;
            if (_v isEqualTo []) exitWith { hint "No vehicles unlocked yet. Mainline operations unlock them." };
            { _box addAction [format ["   %1", getText (configFile >> "CfgVehicles" >> _x >> "displayName")], { params ["", "", "", "_cls"]; [_cls] remoteExec ["camp_fnc_requestVehicle", 2]; }, _x, 1.1, false, true, "", "true", 5] } forEach _v;
            hint "Pick a vehicle from the action menu.";
        }, nil, 1.15, false, true, "", "true", 5];
    } else {
        call camp_fnc_setupFobBox;
    };
    _box addAction ["<t color='#ffd27f'>Long Haul: operations board</t>", { call camp_fnc_board }, nil, 1.6, true, true, "", "true", 5];
    {
        _x params ["_id", "_name"];
        _box addAction [format ["<t color='#ff9f7f'>Start operation: %1</t>", _name], { params ["", "", "", "_id"]; [_id] remoteExec ["camp_fnc_startOp", 2] }, _id, 1.5, true, true, "",
            format ["camp_activeOp == '' && { !('%1' in (camp_state get 'ops')) } && { ((camp_cfg get 'ops') select { !((_x select 0) in (camp_state get 'ops')) } select [0, 3]) findIf { (_x select 0) == '%1' } >= 0 }", _id], 5];
    } forEach (camp_cfg get "ops");
    _box addAction ["<t color='#ff5f5f'>Abort the current operation</t>", { remoteExec ["camp_fnc_abortOp", 2] }, nil, 0.2, false, true, "", "camp_activeOp != ''", 5];
};

camp_fnc_clientSetup = {
    waitUntil { !isNil "camp_state" };
    // pick Main in game when the mission has no camp_main marker: drive 4+ km from the FOB and use this
    player addAction ["<t color='#ffd27f'>Establish Main (rear base) here</t>", { [player] remoteExec ["camp_fnc_setMain", 2] }, nil, 0.3, false, true, "",
        "(camp_state getOrDefault ['main', []]) isEqualTo [] && { getMarkerType 'camp_main' == '' } && { isNull objectParent player } && { player distance2D (call camp_fnc_fob) > 4000 }"];
    // dying costs the hauled kit you carried
    player addEventHandler ["Killed", {
        params ["_u"];
        private _gear = (flatten (getUnitLoadout _u)) select { _x isEqualType "" && { _x != "" } };
        private _std = if (isNil "PROG_fnc_allowed") then { [] } else { [createHashMapFromArray [["levels", createHashMap], ["specials", []], ["parts", []], ["assets", []]]] call PROG_fnc_allowed };
        private _lost = (_gear - _std) arrayIntersect (camp_state get "fob_items");
        if (_lost isNotEqualTo []) then { [_lost] remoteExec ["camp_fnc_lostKit", 2] };
    }];
    // boxes can appear later (Main chosen in game), so keep looking
    private _done = [];
    while { true } do {
        {
            _x params ["_var", "_isMain"];
            private _b = missionNamespace getVariable [_var, objNull];
            if (!isNull _b && { !(_b in _done) }) then { [_b, _isMain] call camp_fnc_boxActions; _done pushBack _b };
        } forEach [["camp_main_box", true], ["camp_fob_box", false]];
        sleep 5;
    };
};

camp_fnc_lostKit = {
    params ["_lost"];
    // Easy loses only part of it (camp_rules.sqf)
    if (!isNil "camp_fnc_kitLossShare") then {
        private _share = call camp_fnc_kitLossShare;
        if (_share < 1) then { _lost = (_lost call BIS_fnc_arrayShuffle) select [0, ceil (count _lost * _share)] };
    };
    camp_state set ["fob_items", (camp_state get "fob_items") - _lost];
    call camp_fnc_save;
    remoteExec ["camp_fnc_setupFobBox", 0];
    ["KIT_LOST", [["n", count _lost]]] call camp_fnc_log;
};

// ------------------------------------------------------------ start
// operations and flags: every machine needs the functions (actions call them by remoteExec)
call compile preprocessFileLineNumbers (LH_root + "campaign\camp_ops.sqf");
call compile preprocessFileLineNumbers (LH_root + "campaign\camp_flags.sqf");
if (isServer) then {
    camp_state = call camp_fnc_load;
    publicVariable "camp_state";
}; 
// rules, board, evidence, civilians, enemy AI, door gear, HUD (design notes 19 Dec 2026)
{ call compile preprocessFileLineNumbers (LH_root + "campaign\" + _x) } forEach
    ["camp_rules.sqf", "camp_board.sqf", "camp_evidence.sqf", "camp_civ.sqf", "camp_ai.sqf", "camp_doorgear.sqf", "camp_hud.sqf"];
if (isServer) then {
    call camp_fnc_applyUnlocks;
    // FOB vehicles come back at the FOB
    private _fob = call camp_fnc_fob;
    if (_fob isNotEqualTo []) then {
        {
            private _p = _fob findEmptyPosition [15, 120, _x];
            if (_p isNotEqualTo []) then { private _v = createVehicle [_x, _p, [], 0, "NONE"]; _v setVariable ["camp_fob", true, true] };
        } forEach (camp_state get "fob_vehicles");
        // respawn at the FOB (Antistasi already has its own HQ respawn, respawn_guerrila)
        if (isNil "respawnTeamPlayer") then {
            private _r = createMarker [format ["respawn_%1", ["west", "east", "guerrila", "civilian"] select ([west, east, independent, civilian] find (call camp_fnc_side)) max 0], _fob];
            _r setMarkerAlpha 0;
        };
    };
    // the FOB pool forgets vehicles that die after delivery
    addMissionEventHandler ["EntityKilled", {
        params ["_v"];
        if (_v getVariable ["camp_fob", false]) then {
            private _i = (camp_state get "fob_vehicles") find typeOf _v;
            if (_i >= 0) then { (camp_state get "fob_vehicles") deleteAt _i; call camp_fnc_save };
        };
    }];
    // Antistasi tells us when a zone changes hands (CBA event, checked in Ultimate's source)
    if (!isNil "CBA_fnc_addEventHandler") then {
        ["A3A_event_serverMarkerChange", {
            params ["_marker", "_winner", "_loser"];
            private _held = call camp_fnc_held;
            ["ZONE", [["marker", _marker], ["winner", _winner], ["held", _held]]] call camp_fnc_log;
            private _ready = (camp_cfg get "ops") select { !((_x select 0) in (camp_state get "ops")) && { (_x select 2) <= _held } && { (_x select 2) > camp_lastHeldGate } };
            if (_ready isNotEqualTo []) then {
                camp_lastHeldGate = _held;
                format ["Map held: %1%%. Ready: %2", _held, (_ready apply { _x select 1 }) joinString ", "] remoteExec ["hint", 0];
            };
        }] call CBA_fnc_addEventHandler;
    };
    camp_lastHeldGate = call camp_fnc_held;
    [] spawn { while { true } do { call camp_fnc_ensureBoxes; sleep 10 } };
    ["INIT", [["held", call camp_fnc_held], ["ops", (camp_state get "ops") joinString ","], ["main", str (call camp_fnc_main)], ["fob", str _fob],
              ["antistasi", !isNil "markersX"]]] call camp_fnc_log;
};
if (hasInterface) then { [] spawn camp_fnc_clientSetup };
