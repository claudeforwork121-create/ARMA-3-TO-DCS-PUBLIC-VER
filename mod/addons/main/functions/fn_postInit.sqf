/*
    LH_fnc_postInit  -  starts Operation Long Haul inside Antistasi Ultimate (every machine).

    - A mission that carries its own copy of the scripts (an Eden test mission set up by
      tools\pc_setup.ps1) wins: the mod stays out of the way.
    - Otherwise it waits for Antistasi's server setup (serverInitDone, set by Antistasi's
      fn_initServer.sqf), then runs progression, the AI CAS pilot, the ISR drone, the pod view
      and the campaign from this addon (LH_root = "\lh\main\").
    - Without Antistasi it does nothing, unless the mission sets LH_force = true in its init.sqf.
    - Survivability (ACE medical) settings are applied on the server, same values as
      arma\campaign\cba_settings.sqf.
*/
if (fileExists "campaign\camp_init.sqf" || { fileExists "ai_cas\ai_cas_init.sqf" }) exitWith {
    diag_log text "[LH] the mission has its own copy of the Long Haul scripts; the mod stays idle";
};
LH_root = "\lh\main\";

[] spawn {
    private _anti = isClass (configFile >> "CfgPatches" >> "A3A_core") || { isClass (configFile >> "CfgPatches" >> "a3a_core") };
    private _t = time + 60;
    waitUntil { sleep 1; !isNil "serverInitDone" || { !isNil "LH_force" } || { !_anti && { time > _t } } };
    if (isNil "serverInitDone" && { isNil "LH_force" }) exitWith { diag_log text "[LH] no Antistasi running and LH_force not set: not starting" };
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
            ["ace_medical_treatment_advancedBandages", 1], ["ace_medical_treatment_woundReopenChance", 0.5]
        ];
    };
    if (hasInterface) then { waitUntil { !isNull player } };
    [] execVM (LH_root + "progression\prog_init.sqf");
    sleep 1;
    [] execVM (LH_root + "ai_cas\ai_cas_init.sqf");
    [] execVM (LH_root + "ai_cas\ai_cas_isr.sqf");
    [] execVM (LH_root + "ai_cas\ai_cas_view.sqf");
    sleep 1;
    [] execVM (LH_root + "campaign\camp_init.sqf");
};
