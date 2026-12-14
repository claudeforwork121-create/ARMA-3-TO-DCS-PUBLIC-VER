/*
    Phase 0 / Test 7: does a script-driven BLUFOR jet (the bridge's server "shadow jet")
    show up live on the cTab 1erGTD tablet's Blue Force Tracking, with a callsign?

    Mods: CBA_A3 + cTab 1erGTD (+ ACE if you use it). Optional: Better CAS Environment (BCE).
    Run (single player, Eden preview, BLUFOR player with a cTab Android or tablet item):
        1. Put this file and bridge_fnc_orient.sqf in the mission folder.
        2. Debug console -> LOCAL EXEC:
               BT7_hide = false; [] execVM "test7_ctab_bft.sqf";
        3. Open the cTab device (self-interaction menu or your CBA keybind).
           A BLUFOR A-164 with callsign "HAWG 11" circles you at 3 km / 400 m AGL.
        4. Repeat with  BT7_hide = true;  (hidden objects may drop off the tracker).
        If BCE is loaded, also check its ATAK view.
        Stop: BT7_stop = true;

    Report for hide=false and hide=true:
        Shows on cTab?  Correct callsign?  Icon moves smoothly or jumps (how often)?
        Shows in BCE ATAK (if loaded)?  FPS with the tablet open?
*/
if (isNil "bridge_fnc_orient") then {
    bridge_fnc_orient = compile preprocessFileLineNumbers "bridge_fnc_orient.sqf";
};
if (!isNil "BT7_eh") then {
    removeMissionEventHandler ["EachFrame", BT7_eh];
    { deleteVehicle _x } forEach (crew BT7_jet); deleteVehicle BT7_jet;
};
BT7_stop = false;
if (isNil "BT7_hide")  then { BT7_hide = false };
if (isNil "BT7_class") then { BT7_class = "B_Plane_CAS_01_dynamicLoadout_F" };

BT7_R = 3000; BT7_V = 120; BT7_AGL = 400;
BT7_center = getPosASL player;
BT7_bank = atan ((BT7_V * BT7_V) / (BT7_R * 9.81));
BT7_omegaDeg = (BT7_V / BT7_R) * 57.2958;

private _start = (ASLToAGL BT7_center) vectorAdd [0, BT7_R, BT7_AGL];
BT7_jet = createVehicle [BT7_class, _start, [], 0, "FLY"];
createVehicleCrew BT7_jet;
{ _x disableAI "ALL"; _x allowDamage false } forEach crew BT7_jet;
BT7_jet allowDamage false;
BT7_jet engineOn true;
(group driver BT7_jet) setGroupIdGlobal ["HAWG 11"];
if (BT7_hide) then { BT7_jet hideObjectGlobal true };

BT7_t0 = diag_tickTime;
BT7_eh = addMissionEventHandler ["EachFrame", {
    if (BT7_stop) exitWith {
        removeMissionEventHandler ["EachFrame", BT7_eh]; BT7_eh = nil;
        { deleteVehicle _x } forEach (crew BT7_jet); deleteVehicle BT7_jet;
        hint "Test 7 stopped";
    };
    private _a = BT7_omegaDeg * (diag_tickTime - BT7_t0);
    private _pos = [(BT7_center select 0) + BT7_R * sin _a, (BT7_center select 1) + BT7_R * cos _a, 0];
    _pos set [2, (getTerrainHeightASL _pos) + BT7_AGL];
    private _vel = [BT7_V * cos _a, -BT7_V * sin _a, 0];
    private _hdg = ((_vel select 0) atan2 (_vel select 1) + 360) mod 360;
    ([_hdg, 0, BT7_bank] call bridge_fnc_orient) params ["_dir", "_up"];
    BT7_jet setPosASL _pos;
    BT7_jet setVectorDirAndUp [_dir, _up];
    BT7_jet setVelocity _vel;
}];

systemChat format ["Test 7 running: hidden=%1, callsign HAWG 11. Open cTab. BT7_stop = true to end.", BT7_hide];
