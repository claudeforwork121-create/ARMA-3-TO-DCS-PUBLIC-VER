/*
    LH_fnc_postInit  -  starts Operation Long Haul from the @long_haul mod (every machine).

    - A mission that carries its own copy of the scripts (an Eden test mission set up by
      tools\pc_setup.ps1) wins: the mod stays out of the way.
    - Inside Antistasi Ultimate it waits for Antistasi's server setup (serverInitDone, set by
      Antistasi's fn_initServer.sqf). In any other mission it starts only with the Addon Option
      "Run in any mission" (or LH_force = true in that mission's init.sqf).
    - Then it runs progression, the AI CAS pilot, the ISR drone, the pod view, the campaign
      (Addon Option "Campaign") and the DCS bridge (Addon Option "Connect to DCS"),
      all from this addon (LH_root = "\lh\main\").
    - Survivability (ACE medical) settings are forced on the server: same values as
      arma\campaign\cba_settings.sqf.
    - Ctrl+Shift+F9 runs the self-test any time; it also runs once at start (Addon Option).
*/
LH_root = "\lh\main\";

if (hasInterface && { !isNil "CBA_fnc_addKeybind" }) then {
    // 67 = F9.  [shift, ctrl, alt]
    ["Operation Long Haul", "lh_selftest", "Run the self-test", { [] execVM (LH_root + "selftest\selftest.sqf"); true }, "", [67, [true, true, false]]] call CBA_fnc_addKeybind;
};

if (fileExists "campaign\camp_init.sqf" || { fileExists "ai_cas\ai_cas_init.sqf" }) exitWith {
    LH_root = "";
    diag_log text "[LH] the mission has its own copy of the Long Haul scripts; the mod stays idle";
};

[] spawn {
    private _anti = isClass (configFile >> "CfgPatches" >> "A3A_core");
    private _any = missionNamespace getVariable ["LH_setting_anyMission", false] || { !isNil "LH_force" };
    if (!_anti && { !_any }) exitWith {
        diag_log text "[LH] not Antistasi and 'Run in any mission' is off: idle";
        if (hasInterface && { missionNamespace getVariable ["LH_setting_selftestOnStart", true] }) then {
            sleep 8;
            systemChat "Long Haul is idle here (not Antistasi). Addon Options > Operation Long Haul > Run in any mission. Ctrl+Shift+F9 = self-test.";
        };
    };
    if (_anti && { !_any }) then { waitUntil { sleep 1; !isNil "serverInitDone" } };
    diag_log text format ["[LH] starting (antistasi=%1)", !isNil "serverInitDone"];

    if (isServer && { !isNil "CBA_settings_fnc_set" }) then {
        {
            _x params ["_k", "_v"];
            [_k, _v, 2, "server"] call CBA_settings_fnc_set;   // 2 = forced by the server
        } forEach [
            ["ace_medical_fatalDamageSource", 0], ["ace_medical_playerDamageThreshold", 3], ["ace_medical_AIDamageThreshold", 1],
            ["ace_medical_statemachine_fatalInjuriesPlayer", 1], ["ace_medical_statemachine_fatalInjuriesAI", 0],
            ["ace_medical_statemachine_cardiacArrestTime", 300], ["ace_medical_bleedingCoefficient", 0.75],
            ["ace_medical_spontaneousWakeUpChance", 0.15], ["ace_medical_limping", 1], ["ace_medical_fractures", 1],
            ["ace_medical_treatment_advancedBandages", 2], ["ace_medical_treatment_woundReopenChance", 0.5]
        ];
    };
    if (hasInterface) then { waitUntil { !isNull player } };
    [] execVM (LH_root + "progression\prog_init.sqf");
    sleep 1;
    [] execVM (LH_root + "ai_cas\ai_cas_init.sqf");
    [] execVM (LH_root + "ai_cas\ai_cas_isr.sqf");
    call compile preprocessFileLineNumbers (LH_root + "ai_cas\ai_cas_rover.sqf");   // pod / drone symbology, cTab feeds
    [] execVM (LH_root + "ai_cas\ai_cas_view.sqf");
    if (missionNamespace getVariable ["LH_setting_dcs", false]) then { [] execVM (LH_root + "bridge\bridge_init.sqf") };
    sleep 1;
    if (missionNamespace getVariable ["LH_setting_campaign", true]) then { [] execVM (LH_root + "campaign\camp_init.sqf") };
    if (hasInterface && { missionNamespace getVariable ["LH_setting_selftestOnStart", true] }) then {
        sleep 10;
        [] execVM (LH_root + "selftest\selftest.sqf");
    };
};
