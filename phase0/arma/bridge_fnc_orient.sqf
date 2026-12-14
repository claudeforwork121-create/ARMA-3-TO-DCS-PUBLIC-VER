/*
    bridge_fnc_orient
    Heading / pitch / bank (degrees) -> [vectorDir, vectorUp] for setVectorDirAndUp.
    Heading: 0 = north, clockwise. Pitch: + nose up. Bank: + right wing down.
    Shared by Test 4 and Test 6. Load once with:
        bridge_fnc_orient = compile preprocessFileLineNumbers "bridge_fnc_orient.sqf";
*/
params ["_h", "_p", "_b"];
private _dir   = [(sin _h) * (cos _p), (cos _h) * (cos _p), sin _p];
private _up0   = [-(sin _h) * (sin _p), -(cos _h) * (sin _p), cos _p];
private _right = [cos _h, -(sin _h), 0];
private _up    = (_up0 vectorMultiply (cos _b)) vectorAdd (_right vectorMultiply (sin _b));
[_dir, _up]
