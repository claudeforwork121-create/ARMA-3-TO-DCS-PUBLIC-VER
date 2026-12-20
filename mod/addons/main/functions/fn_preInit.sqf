/*
    LH_fnc_preInit  -  Long Haul's settings, under Options > Addon Options > "Operation Long Haul".
    (CBA settings have to exist before the mission starts, hence preInit.)
*/
if (isNil "CBA_fnc_addSetting") exitWith {};
["LH_setting_anyMission", "CHECKBOX", ["Run in any mission", "Start Long Haul (AI pilot, drone, campaign) in every mission, not only Antistasi. Missions with their own copy of the scripts always win."],
 "Operation Long Haul", false, 1, {}, true] call CBA_fnc_addSetting;
["LH_setting_campaign", "CHECKBOX", ["Campaign", "Main/FOB, logistics, the 15 operations. Off = only the AI pilot and the drone."],
 "Operation Long Haul", true, 1, {}, true] call CBA_fnc_addSetting;
["LH_setting_difficulty", "LIST", ["Difficulty", "Locked in when a campaign starts. Easy: respawns, lose part of your kit. Middle: one life per op, dying fails it and the enemy reinforces. Iron Man: one life, harder wounds, more enemies."],
 "Operation Long Haul", [[0, 1, 2], ["Easy", "Middle", "Iron Man"], 1], 1, {}, true] call CBA_fnc_addSetting;
["LH_setting_swearing", "CHECKBOX", ["AI pilot swears", "When it gets bad he swears like a real pilot would. Off keeps the voice clean."],
 "Operation Long Haul", true, 0, {}, false] call CBA_fnc_addSetting;
["LH_setting_minimalHud", "CHECKBOX", ["Minimal HUD", "Bodycam style: no ammo counter, group bar, radar or crosshair. Check ammo with ACE (Ctrl+R)."],
 "Operation Long Haul", true, 0, {}, false] call CBA_fnc_addSetting;
["LH_setting_darkNights", "CHECKBOX", ["Dark nights", "Moonless nights stay dark without night vision."],
 "Operation Long Haul", true, 0, {}, false] call CBA_fnc_addSetting;
["LH_setting_dcs", "CHECKBOX", ["Connect to DCS", "Start the DCS bridge (your buddy flies in DCS). Needs @bridge and the DCS side running."],
 "Operation Long Haul", false, 1, {}, true] call CBA_fnc_addSetting;
["LH_setting_selftestOnStart", "CHECKBOX", ["Self-test at start", "Run the PASS / WARN / FAIL self-test a few seconds into each mission. Ctrl+Shift+F9 runs it any time."],
 "Operation Long Haul", true, 0, {}, false] call CBA_fnc_addSetting;
