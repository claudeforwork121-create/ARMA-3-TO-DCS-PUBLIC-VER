/*
    scenario_classes.sqf
    Role -> class names used by scenario_run.sqf. Returns a HashMap.

    Defaults are VANILLA Arma 3 (CSAT / AAF look), so they always load.
    For a Georgia/Russia look, swap in your mod's classes (RHS AFRF, CUP).
    Every swap is a one-line change here; nothing else needs editing.
    Find a class name in game: place the unit in Eden, right-click > Log > Log classes to clipboard.

    Roles marked "check" have no exact vanilla equivalent; the vanilla stand-in is listed.
*/
createHashMapFromArray [
    // infantry
    ["rifleman",   ["O_Soldier_F"]],
    ["mg",         ["O_Soldier_AR_F"]],
    ["at",         ["O_Soldier_LAT_F"]],
    ["aa_soldier", ["O_Soldier_AA_F"]],            // MANPADS gunner

    // vehicles
    ["truck",      ["O_Truck_03_transport_F", "O_Truck_02_transport_F"]],
    ["apc",        ["O_APC_Wheeled_02_rcws_v2_F"]],   // check: BTR-80 in RHS/CUP
    ["ifv",        ["O_APC_Tracked_02_cannon_F"]],    // check: BMP-2 in RHS/CUP
    ["tank",       ["O_MBT_02_cannon_F"]],            // check: T-72 in RHS/CUP

    // air defence (OPFOR Volume section 6)
    ["aaa",        ["O_APC_Tracked_02_AA_F"]],        // check: ZSU-23-4 / ZU-23 truck
    ["shorad",     ["O_APC_Tracked_02_AA_F"]],        // check: Strela-10 / Tor / Pantsir; vanilla has no separate SHORAD
    ["sam",        ["O_SAM_System_04_F"]],            // check: needs the Jets DLC asset; Buk in mods
    ["radar",      ["O_Radar_System_02_F"]],

    // positions and props
    ["bunker",     ["Land_BagBunker_Small_F"]],
    ["hmg",        ["O_HMG_01_high_F"]],

    // others
    ["civilian",   ["C_man_1", "C_man_polo_1_F", "C_man_polo_2_F", "C_man_polo_4_F"]],
    ["friendly",   ["B_Soldier_F", "B_Soldier_AR_F"]],
    ["ir_strobe",  ["B_IRStrobe"]]                    // check: vanilla IR grenade effect; ACE IR strobe may differ
]
