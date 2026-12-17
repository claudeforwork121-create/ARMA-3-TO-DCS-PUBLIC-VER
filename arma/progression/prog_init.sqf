/*
    Bivouac progression: engine. Run on every machine from init.sqf:

        PROG_objectives = ["airbase"];          // optional: this mission's objective type(s)
        [] execVM "progression\prog_init.sqf";

    An object named prog_bivouac becomes your ACE arsenal: standard issue plus whatever you've earned.
    Needs ACE3 and CBA_A3. Saves to each player's own Arma profile.
    Log lines:  [PROG]|<EVENT>|key=value;key=value   (RPT file)
*/
#define PROG_KEY "CPL_PROG_v2"

if (isNil "LH_root") then { LH_root = "" };   // "" in a mission folder; "\lh\main\" from the @long_haul mod
PROG_cat = call compile preprocessFileLineNumbers (LH_root + "progression\prog_catalog.sqf");
if (isNil "PROG_objectives") then { PROG_objectives = []; };
PROG_isrLeft = PROG_cat get "isr_per_mission";

PROG_fnc_log = {
    params ["_ev", ["_kv", []]];
    diag_log text format ["[PROG]|%1|%2", _ev, (_kv apply { format ["%1=%2", _x select 0, _x select 1] }) joinString ";"];
};

// ------------------------------------------------------------------ saved state (per player)

PROG_fnc_load = {
    private _raw = profileNamespace getVariable [PROG_KEY, []];
    private _s = createHashMapFromArray [["levels", []], ["specials", []], ["parts", []], ["assets", []], ["history", []]];
    { _s set [_x select 0, _x select 1]; } forEach _raw;
    _s set ["levels", createHashMapFromArray (_s get "levels")];
    _s
};

PROG_fnc_save = {
    params ["_s"];
    profileNamespace setVariable [PROG_KEY, [
        ["levels", (keys (_s get "levels")) apply { [_x, (_s get "levels") get _x] }], ["specials", _s get "specials"], ["parts", _s get "parts"],
        ["assets", _s get "assets"], ["history", _s get "history"]
    ]];
    saveProfileNamespace;
};

PROG_fnc_catRow = {
    params ["_id"];
    private _i = (PROG_cat get "categories") findIf { (_x select 0) == _id };
    if (_i < 0) exitWith { [] };
    (PROG_cat get "categories") select _i
};

PROG_fnc_level = { params ["_s", "_id"]; (_s get "levels") getOrDefault [_id, 0] };

// ------------------------------------------------------------------ classify every item once

PROG_fnc_kwMatch = {
    params ["_text", "_kws"];
    if (count _kws == 0) exitWith { true };
    (_kws findIf { (_text find (toLower _x)) >= 0 }) >= 0
};

PROG_fnc_tierOf = {
    params ["_row", "_text"];
    private _t = _row select 4;
    private _i = (_row select 5) findIf { [_text, _x select 1] call PROG_fnc_kwMatch };
    if (_i >= 0) then { _t = ((_row select 5) select _i) select 0; };
    _t
};

// category of one CfgWeapons class, or "" for always-available items
PROG_fnc_catOf = {
    params ["_cfg", "_text"];
    private _type = getNumber (_cfg >> "type");
    private _it = getNumber (_cfg >> "ItemInfo" >> "type");
    private _nvg = getText (_cfg >> "simulation") == "NVGoggles" || _it == 616;
    private _found = "";
    {
        if (_found == "") then {
            private _m = _x select 2;
            private _hit = switch (_m select 0) do {
                case "items":  { [_text, _m select 1] call PROG_fnc_kwMatch };
                case "weapon": { _type == (_m select 1) && _it == 0 };
                case "slot":   { _it == (_m select 1) };
                case "gear":   { _it == (_m select 1) };
                case "nvg":    { _nvg };
                default { false };
            };
            if (_hit) then { _found = _x select 0; };
        };
    } forEach (PROG_cat get "categories");
    _found
};

// builds PROG_items: [[class, category or "", tier]], cached for the game session
PROG_fnc_index = {
    if (!isNil "PROG_items") exitWith { PROG_items };
    private _key = format ["%1|%2", count ("true" configClasses (configFile >> "CfgPatches")), str (PROG_cat get "categories")];
    private _cached = uiNamespace getVariable ["PROG_itemsCache", ["", []]];
    if ((_cached select 0) == _key) exitWith { PROG_items = _cached select 1; PROG_items };
    private _rows = createHashMap;
    { _rows set [_x select 0, _x]; } forEach (PROG_cat get "categories");
    private _items = [];
    {
        if (getNumber (_x >> "scope") == 2) then {
            private _text = toLower (getText (_x >> "displayName") + " " + configName _x);
            private _c = [_x, _text] call PROG_fnc_catOf;
            private _t = 0;
            if (_c != "") then { _t = [_rows get _c, _text] call PROG_fnc_tierOf; };
            _items pushBack [configName _x, _c, _t];
        };
    } forEach ("true" configClasses (configFile >> "CfgWeapons"));
    { if (getNumber (_x >> "scope") == 2) then { _items pushBack [configName _x, "", 0]; }; } forEach ("true" configClasses (configFile >> "CfgMagazines"));
    { if (getNumber (_x >> "scope") == 2) then { _items pushBack [configName _x, "", 0]; }; } forEach ("true" configClasses (configFile >> "CfgGlasses"));
    { if (getNumber (_x >> "scope") == 2 && getNumber (_x >> "isBackpack") == 1) then { _items pushBack [configName _x, "", 0]; }; } forEach ("true" configClasses (configFile >> "CfgVehicles"));
    PROG_items = _items;
    uiNamespace setVariable ["PROG_itemsCache", [_key, _items]];
    private _byCat = (PROG_cat get "categories") apply { private _id = _x select 0; format ["%1:%2", _id, { (_x select 1) == _id } count _items] };
    ["INDEX", [["items", count _items], ["per_category", _byCat joinString ","]]] call PROG_fnc_log;
    PROG_items
};

// ------------------------------------------------------------------ specials (aviator kit): locked until earned

PROG_fnc_resolveSelector = {
    params ["_sel"];
    private _out = [];
    private _kind = _sel select 0;
    if (_kind == "class") exitWith {
        { if (isClass (configFile >> "CfgWeapons" >> _x)) then { _out pushBack _x; }; } forEach (_sel select 1);
        _out
    };
    {
        private _cfg = _x;
        if (getNumber (_cfg >> "scope") == 2) then {
            private _text = toLower (getText (_cfg >> "displayName") + " " + configName _cfg);
            private _it = getNumber (_cfg >> "ItemInfo" >> "type");
            private _hit = switch (_kind) do {
                case "nvg":  { (getText (_cfg >> "simulation") == "NVGoggles" || _it == 616) && { [_text, _sel select 1] call PROG_fnc_kwMatch } };
                case "gear": { _it == (_sel select 1) && { [_text, _sel select 2] call PROG_fnc_kwMatch } };
                default { false };
            };
            if (_hit) then { _out pushBack configName _cfg; };
        };
    } forEach ("true" configClasses (configFile >> "CfgWeapons"));
    _out
};

PROG_specialItems = createHashMap;
PROG_fnc_specialItems = {
    params ["_id"];
    private _done = PROG_specialItems getOrDefault [_id, -1];
    if (_done isEqualType []) exitWith { _done };
    private _out = [];
    { _out append ([_x] call PROG_fnc_resolveSelector); } forEach (((PROG_cat get "specials") get _id) select 1);
    _out = _out arrayIntersect _out;
    PROG_specialItems set [_id, _out];
    _out
};

// ------------------------------------------------------------------ arsenal (client)

PROG_fnc_allowed = {
    params ["_s"];
    private _lv = _s get "levels";
    private _allowed = [];
    { if ((_x select 1) == "" || { (_x select 2) <= (_lv getOrDefault [_x select 1, 0]) }) then { _allowed pushBack (_x select 0); }; } forEach (call PROG_fnc_index);
    private _locked = [];
    { if !(_x in (_s get "specials")) then { _locked append ([_x] call PROG_fnc_specialItems); }; } forEach keys (PROG_cat get "specials");
    private _granted = [];
    { _granted append ([_x] call PROG_fnc_specialItems); } forEach (_s get "specials");
    ((_allowed - _locked) + _granted) arrayIntersect ((_allowed - _locked) + _granted)
};

PROG_fnc_setupBox = {
    params ["_box"];
    if (isNull _box) exitWith {};
    if (isNil "ace_arsenal_fnc_initBox") exitWith { ["ERROR", [["msg", "ACE arsenal not loaded"]]] call PROG_fnc_log; };
    private _s = call PROG_fnc_load;
    private _items = [_s] call PROG_fnc_allowed;
    if (!isNil "PROG_boxDone") then { [_box, false] call ace_arsenal_fnc_removeBox; };
    [_box, _items, false] call ace_arsenal_fnc_initBox;   // this player only
    PROG_boxDone = true;
    ["BOX", [["items", count _items]]] call PROG_fnc_log;
};

PROG_fnc_status = {
    private _s = call PROG_fnc_load;
    private _tq = PROG_cat get "tube_quality";
    private _lines = ["<t size='1.2'>Bivouac</t>", ""];
    private _sum = 0; private _max = 0;
    {
        private _l = [_s, _x select 0] call PROG_fnc_level;
        _sum = _sum + _l; _max = _max + (_x select 3);
        private _note = "";
        if ((_x select 0) == "nvg") then { _note = format [" (%1)", _tq select _l]; };
        _lines pushBack format ["%1: tier %2 of %3%4", _x select 1, _l, _x select 3, _note];
    } forEach (PROG_cat get "categories");
    _lines pushBack format ["Total: %1 of %2 tiers", _sum, _max];
    if (count (_s get "specials") > 0) then {
        _lines pushBack "";
        _lines pushBack ("Special: " + (((_s get "specials") apply { ((PROG_cat get "specials") get _x) select 0 }) joinString ", "));
    };
    {
        private _aid = _x; private _A = _y;
        private _need = _A select 1;
        _lines pushBack "";
        if (_aid in (_s get "assets")) then {
            _lines pushBack format ["%1: BUILT", _A select 0];
        } else {
            _lines pushBack format ["%1: %2 of %3 parts", _A select 0, { _x in (_s get "parts") } count _need, count _need];
            { _lines pushBack format ["  [%1] %2", [" ", "X"] select (_x in (_s get "parts")), ((PROG_cat get "parts") get _x) select 0]; } forEach _need;
        };
    } forEach (PROG_cat get "assets");
    hint parseText (_lines joinString "<br/>");
};

// ------------------------------------------------------------------ awards

// server: called by the scenario or the kill house when a mission ends
PROG_fnc_missionEnd = {
    params ["_types", "_passed", ["_why", ""]];
    private _all = PROG_objectives + _types;
    if (sunOrMoon < 0.5) then { _all pushBack "night"; };
    _all = _all arrayIntersect _all;
    ["MISSION_END", [["types", _all joinString ","], ["passed", _passed], ["why", _why]]] call PROG_fnc_log;
    [_all, _passed, _why] remoteExec ["PROG_fnc_awardLocal", allPlayers - entities "HeadlessClient_F"];
};

// is a reward entry still open for this player?
PROG_fnc_open = {
    params ["_s", "_e"];
    if (_e select [0, 4] == "cat:") exitWith {
        private _row = [_e select [4]] call PROG_fnc_catRow;
        count _row > 0 && { ([_s, _e select [4]] call PROG_fnc_level) < (_row select 3) }
    };
    if (_e in (PROG_cat get "parts")) exitWith {
        !(_e in (_s get "parts")) && { !((((PROG_cat get "parts") get _e) select 1) in (_s get "assets")) }
    };
    if (_e in (PROG_cat get "specials")) exitWith { !(_e in (_s get "specials")) };
    false
};

// client: picks and saves this player's one reward
PROG_fnc_awardLocal = {
    params ["_types", "_passed", ["_why", ""]];
    if (!hasInterface) exitWith {};
    if (!_passed) exitWith {
        hint parseText format ["<t size='1.2'>No reward this time</t><br/>%1", _why];
        ["NO_AWARD", [["why", _why]]] call PROG_fnc_log;
    };
    private _s = call PROG_fnc_load;
    private _order = (_types - ["night", "cas", "cqb"]) + (_types arrayIntersect ["night"]) + (_types arrayIntersect ["cas", "cqb"]);
    private _pick = "";
    {
        if (_pick == "") then {
            { if (_pick == "" && { [_s, _x] call PROG_fnc_open }) then { _pick = _x; }; } forEach ((PROG_cat get "tables") getOrDefault [_x, []]);
        };
    } forEach _order;
    if (_pick == "") then { { if (_pick == "" && { [_s, _x] call PROG_fnc_open }) then { _pick = _x; }; } forEach (PROG_cat get "fallback"); };
    if (_pick == "") exitWith { hint "Bivouac: everything is unlocked."; ["NO_AWARD", [["why", "all unlocked"]]] call PROG_fnc_log; };

    private _title = ""; private _extra = "";
    switch (true) do {
        case (_pick select [0, 4] == "cat:"): {
            private _id = _pick select [4];
            private _row = [_id] call PROG_fnc_catRow;
            private _l = ([_s, _id] call PROG_fnc_level) + 1;
            (_s get "levels") set [_id, _l];
            private _new = { (_x select 1) == _id && (_x select 2) == _l } count (call PROG_fnc_index);
            _title = format ["%1: tier %2 of %3", _row select 1, _l, _row select 3];
            _extra = format ["<br/>%1 new items in the bivouac arsenal", _new];
            if (_id == "nvg") then { _extra = _extra + format ["<br/>%1", (PROG_cat get "tube_quality") select _l]; };
        };
        case (_pick in (PROG_cat get "parts")): {
            (_s get "parts") pushBack _pick;
            private _P = (PROG_cat get "parts") get _pick;
            private _aid = _P select 1;
            private _A = (PROG_cat get "assets") get _aid;
            private _have = { _x in (_s get "parts") } count (_A select 1);
            _title = _P select 0;
            if (_have == count (_A select 1)) then {
                (_s get "assets") pushBack _aid;
                _extra = format ["<br/><br/><t color='#9fe870'>%1 assembled.</t><br/>New ability: %2 (from the next mission)", _A select 0, toUpper (_A select 2)];
                ["ASSET_BUILT", [["asset", _aid]]] call PROG_fnc_log;
            } else {
                _extra = format ["<br/>%1: %2 of %3 parts", _A select 0, _have, count (_A select 1)];
            };
        };
        default {
            (_s get "specials") pushBack _pick;
            _title = ((PROG_cat get "specials") get _pick) select 0;
            private _n = count ([_pick] call PROG_fnc_specialItems);
            _extra = format ["<br/>%1 items now in the bivouac arsenal", _n];
            if (_n == 0) then { _extra = "<br/>(Nothing in your loaded mods matched: check the keywords in prog_catalog.sqf)"; };
        };
    };
    (_s get "history") pushBack [(systemTimeUTC select [0, 5]) apply { str _x } joinString "-", _types joinString ",", _pick];
    [_s] call PROG_fnc_save;
    ["AWARD", [["entry", _pick], ["types", _types joinString ","]]] call PROG_fnc_log;
    hint parseText format ["<t size='1.3'>Earned</t><br/><t size='1.1'>%1</t>%2", _title, _extra];
    if (!isNil "prog_bivouac") then { [prog_bivouac] call PROG_fnc_setupBox; };
};

// client: undo the last reward (e.g. score.py found a safety violation the game couldn't see)
PROG_fnc_revokeLast = {
    private _s = call PROG_fnc_load;
    private _h = _s get "history";
    if (count _h == 0) exitWith { hint "Nothing to revoke."; };
    private _e = (_h deleteAt (count _h - 1)) select 2;
    switch (true) do {
        case (_e select [0, 4] == "cat:"): {
            private _id = _e select [4];
            (_s get "levels") set [_id, 0 max (([_s, _id] call PROG_fnc_level) - 1)];
        };
        case (_e in (PROG_cat get "parts")): {
            private _i = (_s get "parts") find _e;
            if (_i >= 0) then { (_s get "parts") deleteAt _i; };
            private _aid = ((PROG_cat get "parts") get _e) select 1;
            private _ai = (_s get "assets") find _aid;
            if (_ai >= 0) then { (_s get "assets") deleteAt _ai; };
        };
        default {
            private _i = (_s get "specials") find _e;
            if (_i >= 0) then { (_s get "specials") deleteAt _i; };
        };
    };
    [_s] call PROG_fnc_save;
    ["REVOKE", [["entry", _e]]] call PROG_fnc_log;
    hint format ["Revoked: %1", _e];
    if (!isNil "prog_bivouac") then { [prog_bivouac] call PROG_fnc_setupBox; };
};

// ------------------------------------------------------------------ ISR (MQ-9)

PROG_fnc_hasTerminal = {
    ((assignedItems player) findIf { ((toLower _x) find "uavterminal") >= 0 }) >= 0
};

PROG_fnc_isrClass = {
    private _found = "";
    {
        if (_found == "") then {
            if (_x select [0, 3] == "kw:") then {
                private _kw = toLower (_x select [3]);
                {
                    if (_found == "" && { getNumber (_x >> "scope") == 2 && { getNumber (_x >> "isUav") == 1 } && { ((toLower (getText (_x >> "displayName") + " " + configName _x)) find _kw) >= 0 } }) then { _found = configName _x; };
                } forEach ("true" configClasses (configFile >> "CfgVehicles"));
            } else {
                if (isClass (configFile >> "CfgVehicles" >> _x)) then { _found = _x; };
            };
        };
    } forEach (PROG_cat get "isr_uav");
    _found
};

// server
PROG_fnc_isrSpawn = {
    params ["_pos", "_requester"];
    private _cls = call PROG_fnc_isrClass;
    if (_cls == "") exitWith { "ISR: no UAV class found" remoteExec ["hint", _requester]; };
    private _alt = PROG_cat get "isr_alt";
    private _start = _pos getPos [8000, random 360];
    _start set [2, _alt];
    private _uav = createVehicle [_cls, _start, [], 0, "FLY"];
    createVehicleCrew _uav;
    { _uav setPylonLoadout [_forEachIndex + 1, ""]; } forEach getPylonMagazines _uav;   // ISR only: no weapons
    _uav flyInHeight _alt;
    private _wp = (group _uav) addWaypoint [_pos, 0];
    _wp setWaypointType "LOITER";
    _wp setWaypointLoiterType "CIRCLE_L";
    _wp setWaypointLoiterRadius (PROG_cat get "isr_radius");
    (group _uav) setCombatMode "BLUE";
    ["ISR_SPAWN", [["class", _cls], ["x", (_pos select 0) toFixed 0], ["y", (_pos select 1) toFixed 0]]] call PROG_fnc_log;
    [_uav] remoteExec ["PROG_fnc_isrConnect", _requester];
    [_uav, _requester] spawn {
        params ["_uav", "_requester"];
        private _end = time + (PROG_cat get "isr_minutes") * 60;
        waitUntil { sleep 5; time > _end || !alive _uav };
        if (alive _uav) then {
            "ISR: MQ-9 is off station (fuel)." remoteExec ["hint", _requester];
            { deleteVehicle _x; } forEach crew _uav;
            deleteVehicle _uav;
        } else {
            "ISR: the MQ-9 was lost." remoteExec ["hint", _requester];
        };
        ["ISR_END", [["shot_down", !alive _uav && !isNull _uav]]] call PROG_fnc_log;
    };
};

// client
PROG_fnc_isrConnect = {
    params ["_uav"];
    player connectTerminalToUAV _uav;
    hint parseText format ["<t size='1.2'>ISR inbound</t><br/>MQ-9 on station in a few minutes.<br/>Connected to your UAV terminal; also on cTab's UAV feed.<br/>%1 min on station.", PROG_cat get "isr_minutes"];
};

PROG_fnc_isrRequest = {
    if (PROG_isrLeft <= 0) exitWith { hint "ISR: no sorties left this mission."; };
    if !(call PROG_fnc_hasTerminal) exitWith { hint "ISR: you need a UAV terminal in your GPS slot (JTAC electronics tier 2)."; };
    PROG_isrLeft = PROG_isrLeft - 1;
    [getPosASL player, player] remoteExec ["PROG_fnc_isrSpawn", 2];
};

// ------------------------------------------------------------------ client start

if (hasInterface) then {
    [] spawn {
        waitUntil { !isNull player && { time > 1 } };
        private _s = call PROG_fnc_load;
        private _lv = (PROG_cat get "categories") apply { format ["%1=%2", _x select 0, [_s, _x select 0] call PROG_fnc_level] };
        ["START", [["levels", _lv joinString ","], ["parts", count (_s get "parts")], ["assets", (_s get "assets") joinString ","]]] call PROG_fnc_log;
        { ["SPECIAL", [["id", _x], ["classes", count ([_x] call PROG_fnc_specialItems)]]] call PROG_fnc_log; } forEach keys (PROG_cat get "specials");
        if (!isNil "prog_bivouac") then {
            [prog_bivouac] call PROG_fnc_setupBox;
            prog_bivouac addAction ["<t color='#9fe870'>Bivouac: progress</t>", { call PROG_fnc_status; }, nil, 1.5, true, true, "", "true", 5];
        };
        if ("mq9" in (_s get "assets")) then {
            player addAction ["<t color='#7fd3ff'>Request ISR (MQ-9)</t>", { call PROG_fnc_isrRequest; }, nil, 0.5, false, true, "",
                "PROG_isrLeft > 0 && { call PROG_fnc_hasTerminal }"];
        };
    };
};
