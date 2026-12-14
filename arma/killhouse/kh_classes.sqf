/*
    kh_classes.sqf  -  class names used by kh_run.sqf. Returns a HashMap.

    Walls and glass: the first class in each list that exists in your game is used,
    and the choice is printed to systemChat. All vanilla, so something always loads.
    UNVERIFIED: which shoot-house panel looks best and stops bullets. On the first
    run, try each by moving it to the front of its list. You want a panel that is
    taller than a standing man and that AI can't see or shoot through.

    The house's walls run along the panel's model x-axis. If the first run shows
    panels turned 90 degrees, swap the 0 / 90 in kh_run.sqf ("_alongX" line).

    People: vanilla CSAT riflemen and civilians. Swap in RHS AFRF / CUP classes
    the same way as arma/scenario/scenario_classes.sqf.
*/
private _first = {
    params ["_list", "_what"];
    private _pick = _list select 0;
    { if (isClass (configFile >> "CfgVehicles" >> _x)) exitWith { _pick = _x } } forEach _list;
    systemChat format ["Kill house %1: %2", _what, _pick];
    _pick
};
createHashMapFromArray [
    ["wall",  [["Land_Shoot_House_Panels_F", "Land_Shoot_House_Wall_F", "Land_Mil_WallBig_4m_F"], "wall"] call _first],
    // "Glass" in the generator = a see-through panel facing a door. Arma has no bulletproof
    // glass panel; a window panel is the stand-in (you can see AND shoot through it).
    ["glass", [["Land_Shoot_House_Panels_Window_F", "Land_Shoot_House_Panels_Windows_F", "Land_Mil_WallBig_4m_F"], "glass"] call _first],
    ["hostile",  ["O_Soldier_F", "O_Soldier_AR_F", "O_Soldier_lite_F", "O_Soldier_GL_F"]],
    ["civilian", ["C_man_1", "C_man_polo_1_F", "C_man_polo_2_F", "C_man_polo_4_F"]]
]
