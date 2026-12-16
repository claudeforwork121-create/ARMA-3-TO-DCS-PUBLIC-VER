// Operation Long Haul: server-forced CBA settings (see "Campaign Design - Operation Long Haul.md", section 3).
// Starting values. Tune them in Phase 0 by getting shot on purpose.
// Setting names follow ACE3 medical as of 2024-2026. VERIFY against your ACE version:
// open Options > Addon Options > ACE Medical in game and compare the names.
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
force ace_medical_treatment_advancedBandages = 1;
force ace_medical_treatment_woundReopenChance = 0.5;
