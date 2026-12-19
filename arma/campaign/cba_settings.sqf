// Operation Long Haul: server-forced CBA settings (see "docs/design/campaign.md", section 3).
// Starting values. Tune them in Phase 0 by getting shot on purpose.
// Every name and list value below was checked against the ACE3 source (initSettings.inc.sqf of
// medical, medical_damage, medical_statemachine, medical_status, medical_treatment) on 2026-12-19.
// If ACE renames one later, CBA ignores it silently: compare with Options > Addon Options > ACE Medical.
// Put this file in the mission root (or the server's userconfig) as cba_settings.sqf.

// Survivability: limb hits never kill outright
force ace_medical_fatalDamageSource = 0;                 // 0 = only large hits to vital organs
force ace_medical_playerDamageThreshold = 3;             // default 1; higher = more hits to the torso before a fatal one
force ace_medical_AIDamageThreshold = 1;                 // enemies stay normal
force ace_medical_statemachine_fatalInjuriesPlayer = 1;  // 1 = fatal injuries only while in cardiac arrest
force ace_medical_statemachine_fatalInjuriesAI = 0;      // AI: always
force ace_medical_statemachine_cardiacArrestTime = 300;  // seconds for CPR / revival
force ace_medical_bleedingCoefficient = 0.75;            // slower bleeding, still deadly untreated
force ace_medical_spontaneousWakeUpChance = 0.15;
force ace_medical_limping = 1;                           // leg wounds still slow you down
force ace_medical_fractures = 1;                         // fractures on; a splint is needed

// Treatment (with KAT loaded, KAT's own settings layer on top)
force ace_medical_treatment_advancedBandages = 2;          // 2 = enabled, wounds can reopen (1 would make the next line do nothing)
force ace_medical_treatment_woundReopenChance = 0.5;       // half ACE's default chance
