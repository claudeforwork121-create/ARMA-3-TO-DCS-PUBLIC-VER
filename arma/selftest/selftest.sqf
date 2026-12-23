/*
    selftest.sqf  -  first-boot check: run once, get one PASS / WARN / FAIL list.

    Run it in any mission (Eden preview is fine), debug console, LOCAL EXEC:
        [] execVM "selftest\selftest.sqf";
    or let tools\pc_setup.ps1 -SelfTest add it to the test mission's init.sqf.

    What it checks (nothing is changed or spawned):
      - the bridge extension loads (so @bridge is enabled and BattlEye is off) and has
        the AI CAS commands
      - the mods the project depends on are loaded
      - every class the scripts would use exists, and whether it needs a DLC you don't own
      - the mission has the bridge / ai_cas / progression / scenario / kill house files,
        and every script in it compiles
      - config JSON files are readable

    Output: [SELFTEST] lines in the RPT, a summary hint, and the full report on the
    clipboard (paste it to Claude). tools\pc_setup.ps1 -SelfTest collects it for you.
*/
if (isNil "LH_root") then { LH_root = "" };   // "\lh\main\" when run from the @long_haul mod
private _res = [];
private _add = { params ["_lvl", "_what", ["_detail", ""]]; _res pushBack [_lvl, _what, _detail]; diag_log text format ["[SELFTEST]|%1|%2|%3", _lvl, _what, _detail] };
private _isPatch = { params ["_list"]; private _f = ""; { if (_f == "" && { isClass (configFile >> "CfgPatches" >> _x) }) then { _f = _x } } forEach _list; _f };

diag_log text format ["[SELFTEST]|INFO|start|world=%1;version=%2;product=%3", worldName, (productVersion select 2), (productVersion select 0)];

// ------------------------------------------------------------ 1. extension
private _ver = "bridge" callExtension "version";
if (_ver == "") then {
    ["FAIL", "bridge extension", "not loaded: enable @bridge in the Launcher, BattlEye OFF, and check bridge_x64.dll is in <Arma 3>\@bridge"] call _add;
} else {
    private _vnum = { private _p = (_this splitString ".") apply { parseNumber _x }; while { count _p < 3 } do { _p pushBack 0 }; (_p select 0) * 1e6 + (_p select 1) * 1e3 + (_p select 2) };
    private _need = if (isNil "bridge_cfg") then { "0.3.0" } else { bridge_cfg getOrDefault ["dll_min", "0.3.0"] };   // keep in step with bridge_init.sqf
    if ((_ver call _vnum) < (_need call _vnum)) then {
        ["WARN", "bridge extension", format ["version %1 is older than these scripts need (%2): reinstall bridge-dll-windows from the same repo", _ver, _need]] call _add;
    } else {
        ["PASS", "bridge extension", "version " + _ver] call _add;
    };
    private _s = ("bridge" callExtension ["cas_stats", []]) select 0;
    if (_s == "") then {
        ["FAIL", "AI CAS commands in the DLL", "old DLL without cas_*: download the newest bridge-dll-windows artifact"] call _add;
    } else {
        ["PASS", "AI CAS commands in the DLL", "cas_stats=" + _s] call _add;
    };
};

// ------------------------------------------------------------ 2. mods
{
    _x params ["_name", "_patches", "_need"];
    private _p = [_patches] call _isPatch;
    if (_p != "") then { ["PASS", "mod " + _name, _p] call _add } else {
        [["WARN", "FAIL"] select _need, "mod " + _name, "not loaded (CfgPatches " + (_patches joinString " / ") + "). Check the Launcher preset" + (["", "; the class name may also differ: VERIFY"] select !_need)] call _add;
    };
} forEach [
    ["CBA_A3", ["cba_main"], true],
    ["ACE3", ["ace_main"], true],
    ["ACE laser", ["ace_laser"], true],
    ["ACRE2", ["acre_main"], true],
    ["RHS AFRF", ["rhs_main"], true],
    ["RHS USAF", ["rhsusf_main"], true],
    ["RHS GREF", ["rhsgref_main"], false],
    ["CUP Weapons", ["CUP_Weapons_LoadOrder", "CUP_Weapons_WeaponsCore"], false],
    ["CUP Terrains", ["CUP_Terrains_Core", "CUP_Worlds"], false],
    ["LAMBS Danger", ["lambs_danger"], false],
    ["KAT Medical", ["kat_main"], false],
    ["cTab", ["ctab_core", "cTab"], false],
    ["BCE", ["BCE_Main", "bce_main", "BCE_Core"], false],
    ["Antistasi Ultimate", ["A3U_Core", "a3u_core", "A3A_core"], false],
    ["Drewski Replay viewer (watching only)", ["DRPortableDirect"], false]
];

// ------------------------------------------------------------ 3. classes and DLC
private _dlcCheck = {
    params ["_cls", "_what"];
    private _i = getAssetDLCInfo [_cls, configFile >> "CfgVehicles"];
    // [isDlc, isOwned, isInstalled, isAvailable, appId, ...]
    if ((_i param [0, false]) && { !(_i param [1, true]) }) then {
        ["WARN", _what + " needs a DLC", format ["%1 is DLC content you don't own (appId %2): it will nag or be locked. Pick another class", _cls, _i param [4, "?"]]] call _add;
    };
};
private _findV = {
    params ["_cands", "_kind"];
    private _f = "";
    {
        if (_f != "") exitWith {};
        if (_x select [0, 3] == "kw:") then {
            private _kw = toLower (_x select [3]);
            { if (_f == "" && { getNumber (_x >> "scope") == 2 } && { (configName _x) isKindOf [_kind, configFile >> "CfgVehicles"] } && { ((toLower (getText (_x >> "displayName") + " " + configName _x)) find _kw) >= 0 }) then { _f = configName _x } } forEach ("true" configClasses (configFile >> "CfgVehicles"));
        } else { if (isClass (configFile >> "CfgVehicles" >> _x)) then { _f = _x } };
    } forEach _cands;
    _f
};

// AI CAS jet and stores (same lists as ai_cas_init.sqf defaults)
private _jet = [["kw:a-10c", "RHS_A10", "kw:a-10", "B_Plane_CAS_01_dynamicLoadout_F"], "Plane"] call _findV;
if (_jet == "") then { ["FAIL", "AI CAS aircraft", "no A-10 and no vanilla Wipeout found"] call _add } else {
    [["PASS", "WARN"] select (_jet == "B_Plane_CAS_01_dynamicLoadout_F"), "AI CAS aircraft", _jet + (["", " (vanilla stand-in: the A-10 mods aren't loaded)"] select (_jet == "B_Plane_CAS_01_dynamicLoadout_F"))] call _add;
    [_jet, "AI CAS aircraft"] call _dlcCheck;
};
{
    _x params ["_k", "_list"];
    private _f = ""; { if (_f == "" && { isClass (configFile >> "CfgAmmo" >> _x) }) then { _f = _x } } forEach _list;
    if (_f == "") then { ["FAIL", "AI CAS ammo " + _k, "none of " + (_list joinString ", ")] call _add } else {
        [["PASS", "WARN"] select (_f != (_list select 0)), "AI CAS ammo " + _k, _f + (["", " (fallback: first choice missing, VERIFY the RHS class name)"] select (_f != (_list select 0)))] call _add;
    };
} forEach [["lgb", ["rhs_ammo_gbu12", "Bo_GBU12_LGB"]], ["bomb", ["rhs_ammo_mk82", "Bo_Mk82"]], ["gun", ["rhs_ammo_PGU13B_HE", "Gatling_30mm_HE_Plane_CAS_01_F", "B_30mm_HE"]]];

// ISR ladder
{
    _x params ["_name", "_c"];
    private _f = [_c, "Air"] call _findV;
    private _std = _c select (count _c - 1);
    if (_f == "") then { ["FAIL", "ISR " + _name, "no class"] call _add } else {
        [["PASS", "WARN"] select (_f == _std), "ISR " + _name, _f + (["", " (stand-in model; the real one isn't in your mods)"] select (_f == _std))] call _add;
        [_f, "ISR " + _name] call _dlcCheck;
    };
} forEach [["Raven", ["kw:raven", "kw:rq-11", "B_UAV_01_F"]], ["ScanEagle", ["kw:scaneagle", "kw:scan eagle", "B_UAV_02_dynamicLoadout_F"]],
           ["Shadow", ["kw:rq-7", "kw:shadow", "B_UAV_02_dynamicLoadout_F"]], ["MQ-9", ["kw:mq-9", "kw:mq9", "kw:reaper", "B_UAV_02_dynamicLoadout_F"]]];

// scenario and kill house class lists, if the mission has them
{
    _x params ["_file", "_what"];
    if (fileExists (LH_root + _file)) then {
        private _m = call compile preprocessFileLineNumbers (LH_root + _file);
        if (_m isEqualType createHashMap) then {
            {
                private _role = _x;
                private _list = if (_y isEqualType []) then { _y } else { [_y] };
                {
                    if (_x isEqualType "") then {
                        if (!isClass (configFile >> "CfgVehicles" >> _x)) then { ["FAIL", _what + " class", format ["%1 (%2) doesn't exist", _x, _role]] call _add } else { [_x, _what + " " + _role] call _dlcCheck };
                    };
                } forEach _list;
            } forEach _m;
            ["PASS", _what + " classes", format ["%1 roles checked", count keys _m]] call _add;
        };
    };
} forEach [["scenario\scenario_classes.sqf", "scenario"], ["killhouse\kh_classes.sqf", "kill house"]];

// campaign operation classes (needs camp_ops.sqf loaded: run the self-test after the campaign starts)
if (!isNil "camp_fnc_roleClass") then {
    {
        private _c = [_x] call camp_fnc_roleClass;
        if (_c == "") then { ["FAIL", "op class " + _x, "nothing found; edit camp_fnc_roleClass"] call _add } else {
            ["PASS", "op class " + _x, _c] call _add;
            if (isClass (configFile >> "CfgVehicles" >> _c)) then { [_c, "op class " + _x] call _dlcCheck };
        };
    } forEach ["truck", "ammo", "car", "apc", "ifv", "tank", "aa", "staticaa", "mg", "at", "radar", "officer", "captive", "intel", "radio"];
    private _inf = [8] call camp_fnc_infantryGroup;
    [["FAIL", "PASS"] select (count _inf > 0), "op infantry", _inf joinString ", "] call _add;
};

// ------------------------------------------------------------ 4. mission files and compile check
private _scripts = [
    "bridge\bridge_init.sqf", "ai_cas\ai_cas_init.sqf", "ai_cas\ai_cas_sensor.sqf", "ai_cas\ai_cas_view.sqf", "ai_cas\ai_cas_isr.sqf",
    "progression\prog_init.sqf", "progression\prog_catalog.sqf",
    "scenario\scenario_run.sqf", "killhouse\kh_run.sqf", "killhouse\kh_layout.sqf",
    "campaign\camp_init.sqf", "campaign\camp_ops.sqf", "campaign\camp_flags.sqf", "ops_graphics_markers.sqf", "bellum\init.sqf"
];
private _found = 0;
{
    private _f = if ((_x select [0, 6]) == "bellum" || { _x == "ops_graphics_markers.sqf" }) then { _x } else { LH_root + _x };
    if (fileExists _f) then {
        _found = _found + 1;
        private _txt = preprocessFileLineNumbers _f;
        compile _txt;   // a syntax error shows as an "Error" line in the RPT right here
        if (_txt == "") then { ["FAIL", "script " + _x, "empty after preprocessing"] call _add } else {
            ["PASS", "script " + _x, "found; compile check passed (watch the RPT for 'Error' lines just above this one)"] call _add;
        };
    };
} forEach _scripts;
if (_found == 0) then { ["WARN", "mission scripts", "none of the project's scripts are in this mission (run pc_setup.ps1 with -Mission)"] call _add };

{
    private _f = LH_root + _x;
    if (fileExists _f) then {
        private _t = loadFile _f;
        if (_t find "{" < 0) then { ["FAIL", "config " + _x, "unreadable or not JSON"] call _add } else { ["PASS", "config " + _x, format ["%1 bytes", count _t]] call _add };
    } else {
        if (fileExists (LH_root + "bridge\bridge_init.sqf")) then { ["FAIL", "config " + _x, "missing: the bridge won't start without it"] call _add };
    };
} forEach ["bridge\transform.json", "bridge\weapon_map.json"];

if (fileExists "cba_settings.sqf") then {
    private _v = missionNamespace getVariable ["ace_medical_playerDamageThreshold", -1];
    if (_v == 3) then { ["PASS", "survivability settings", "ace_medical_playerDamageThreshold=3 is active"] call _add } else {
        ["WARN", "survivability settings", format ["cba_settings.sqf is in the mission but ace_medical_playerDamageThreshold=%1 (want 3). Setting names may differ in your ACE version", _v]] call _add;
    };
};

// what each DCS weapon will spawn as in this mod set (same rules as bridge_fnc_resolveAmmo)
if (fileExists (LH_root + "bridge\weapon_map.json")) then {
    private _t = loadFile (LH_root + "bridge\weapon_map.json");
    private _rows = _t regexFind ["""([A-Za-z0-9_\*]+)"":\s*\{""arma"":\s*""([^""]+)""", 0];
    {
        private _key = (_x select 1) select 0;
        private _spec = (_x select 2) select 0;
        private _res = ""; private _how = "";
        {
            if (_res == "") then {
                if (_x select [0, 3] == "kw:") then {
                    private _k = toLower (((_x select [3]) splitString "_- ") joinString "");
                    private _hits = ("true" configClasses (configFile >> "CfgAmmo")) select { ((toLower ((configName _x splitString "_- ") joinString "")) find _k) >= 0 } apply { configName _x };
                    if (_hits isNotEqualTo []) then { _res = ([_hits, [], { count _x }, "ASCEND"] call BIS_fnc_sortBy) select 0; _how = "by keyword " + _x + " (pin it in weapon_map.json)" };
                } else {
                    if (isClass (configFile >> "CfgAmmo" >> _x)) then { _res = _x; _how = "" } else {
                        if (isClass (configFile >> "CfgMagazines" >> _x)) then {
                            private _a = getText (configFile >> "CfgMagazines" >> _x >> "ammo");
                            if (isClass (configFile >> "CfgAmmo" >> _a)) then { _res = _a; _how = "from magazine " + _x };
                        };
                    };
                };
            };
        } forEach (_spec splitString "|");
        if (_res == "") then { ["FAIL", "weapon " + _key, "nothing in " + _spec + " exists: the fallback Mk-82 will be used"] call _add } else {
            [["PASS", "WARN"] select (_how != "" && { _how select [0, 2] == "by" }), "weapon " + _key, _res + (["", " (" + _how + ")"] select (_how != ""))] call _add;
        };
    } forEach _rows;
};

// ------------------------------------------------------------ 5. terrain note
if (fileExists (LH_root + "bridge\bridge_init.sqf") && { ["tskhinvali", toLower worldName] call BIS_fnc_inString || { ["sokhumi", toLower worldName] call BIS_fnc_inString } || { ["georgia", toLower worldName] call BIS_fnc_inString } }) then {
    ["PASS", "terrain", format ["%1 is a real-world Georgia map. Next: calibrate (README) until RMS < 5 m", worldName]] call _add;
} else { if (fileExists (LH_root + "bridge\bridge_init.sqf")) then {
    ["WARN", "terrain", format ["map is %1. The DCS bridge assumes an Arma map matching the 16 km Gori box; until that exists, bombs land at the right coordinates on different ground. Use PMC Georgia Tskhinvali (docs/setup/georgia-terrain.md)", worldName]] call _add;
} };

// ------------------------------------------------------------ summary
private _n = { params ["_l"]; { (_x select 0) == _l } count _res };
private _sum = format ["SELF-TEST: %1 PASS, %2 WARN, %3 FAIL", ["PASS"] call _n, ["WARN"] call _n, ["FAIL"] call _n];
diag_log text format ["[SELFTEST]|SUMMARY|%1|", _sum];
private _lines = [_sum, ""] + ((_res select { (_x select 0) != "PASS" }) apply { format ["%1  %2: %3", _x select 0, _x select 1, _x select 2] })
               + [""] + ((_res select { (_x select 0) == "PASS" }) apply { format ["PASS  %1: %2", _x select 1, _x select 2] });
if (hasInterface) then {
    copyToClipboard (_lines joinString endl);
    hint parseText format ["<t size='1.2'>%1</t><br/><br/>%2<br/><br/>Full report copied to the clipboard.", _sum,
        ((_res select { (_x select 0) == "FAIL" }) apply { format ["<t color='#ff5555'>FAIL</t> %1", _x select 1] }) joinString "<br/>"];
    systemChat _sum;
};
_res
