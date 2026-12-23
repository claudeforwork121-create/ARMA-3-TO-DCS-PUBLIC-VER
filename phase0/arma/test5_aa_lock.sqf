/*
    Phase 0 / Test 5: can Arma air defense lock and hit a script-driven "shadow jet"
    on the server, and does hiding it (hideObjectGlobal) break that?

    Run (single player / Eden preview counts as server). Play as a BLUFOR soldier
    in open ground. Test WITHOUT ACE first, then with ACE if you use it.
        1. Put this file and bridge_fnc_orient.sqf in the mission folder.
        2. Debug console -> SERVER EXEC (or LOCAL in SP):
               BT5_hide = false; [] execVM "test5_aa_lock.sqf";
           You get a Titan AA launcher, and an AI Cheetah AA spawns 50 m away.
           An OPFOR jet circles you (3 km radius, 400 m AGL, 120 m/s) with
           a disabled AI crew. Damage to it is blocked but every hit is logged.
        3. Try to lock it with the Titan. Watch whether the Cheetah engages.
        4. Repeat with  BT5_hide = true;
        Stop: BT5_stop = true;

    Report for hide=false and hide=true:
        Titan locks?  Cheetah fires?  "HIT" lines appear (systemChat + RPT)?
*/
if (isNil "bridge_fnc_orient") then {
    bridge_fnc_orient = compile preprocessFileLineNumbers "bridge_fnc_orient.sqf";
};
if (!isNil "BT5_eh") then {
    removeMissionEventHandler ["EachFrame", BT5_eh];
    { deleteVehicle _x } forEach (crew BT5_jet); deleteVehicle BT5_jet;
    if (!isNil "BT5_aa") then { { deleteVehicle _x } forEach (crew BT5_aa); deleteVehicle BT5_aa };
};
BT5_stop = false;
if (isNil "BT5_hide")  then { BT5_hide = false };

// Run once per aircraft: BT5_heli = true flies the Apache stand-in low and slow (RHS AH-64D if
// loaded, else the vanilla AH-99); false (default) the A-10 stand-in. Chosen fresh every run.
// To try another class or circle: BT5_userClass / BT5_userR / BT5_userV / BT5_userAGL.
if (isNil "BT5_heli") then { BT5_heli = false };
BT5_class = if (!isNil "BT5_userClass") then { BT5_userClass } else { if (BT5_heli) then { (["RHS_AH64D", "B_Heli_Attack_01_dynamicLoadout_F"] select { isClass (configFile >> "CfgVehicles" >> _x) }) param [0, "B_Heli_Attack_01_dynamicLoadout_F"] } else { "O_Plane_CAS_02_dynamicLoadout_F" } };
BT5_R   = missionNamespace getVariable ["BT5_userR",   [3000, 600] select BT5_heli];
BT5_V   = missionNamespace getVariable ["BT5_userV",   [120, 35] select BT5_heli];
BT5_AGL = missionNamespace getVariable ["BT5_userAGL", [400, 40] select BT5_heli];
systemChat format ["Test 5: %1, circle %2 m at %3 m/s, %4 m up", BT5_class, BT5_R, BT5_V, BT5_AGL];
BT5_center = getPosASL player;
BT5_bank = atan ((BT5_V * BT5_V) / (BT5_R * 9.81));
BT5_omegaDeg = (BT5_V / BT5_R) * 57.2958;
BT5_hits = [];

// Shooter kit
player addWeapon "launch_B_Titan_F";
player addSecondaryWeaponItem "Titan_AA";
player addItemToBackpack "Titan_AA";

// AI Cheetah next to the player
BT5_aa = createVehicle ["B_APC_Tracked_01_AA_F", (getPos player) vectorAdd [50, 0, 0], [], 0, "NONE"];
createVehicleCrew BT5_aa;
BT5_aa setVehicleAmmo 1;

// Shadow jet with an OPFOR crew that does nothing
private _start = (ASLToAGL BT5_center) vectorAdd [0, BT5_R, BT5_AGL];
BT5_jet = createVehicle [BT5_class, _start, [], 0, "FLY"];
createVehicleCrew BT5_jet;
{ _x disableAI "ALL"; _x allowDamage false } forEach crew BT5_jet;
BT5_jet engineOn true;
BT5_jet addEventHandler ["HandleDamage", {
    params ["_unit", "_selection", "_damage", "_source", "_projectile"];
    if (_damage > 0.001) then {
        private _line = format ["HIT t=%1 part=%2 dmg=%3 by=%4 ammo=%5",
            time toFixed 1, _selection, _damage toFixed 3, typeOf _source, _projectile];
        BT5_hits pushBack _line;
        systemChat _line;
        diag_log ("ARMABRIDGE T5 " + _line);
    };
    0
}];
if (BT5_hide) then { BT5_jet hideObjectGlobal true };

BT5_t0 = diag_tickTime;
BT5_eh = addMissionEventHandler ["EachFrame", {
    if (BT5_stop) exitWith {
        removeMissionEventHandler ["EachFrame", BT5_eh]; BT5_eh = nil;
        { deleteVehicle _x } forEach (crew BT5_jet); deleteVehicle BT5_jet;
        { deleteVehicle _x } forEach (crew BT5_aa); deleteVehicle BT5_aa;
        hint format ["Test 5 stopped. %1 hit events.", count BT5_hits];
    };
    private _t = diag_tickTime - BT5_t0;
    private _a = BT5_omegaDeg * _t;
    private _pos = [(BT5_center select 0) + BT5_R * sin _a, (BT5_center select 1) + BT5_R * cos _a, 0];
    _pos set [2, (getTerrainHeightASL _pos) + BT5_AGL];
    private _vel = [BT5_V * cos _a, -BT5_V * sin _a, 0];
    private _hdg = ((_vel select 0) atan2 (_vel select 1) + 360) mod 360;
    ([_hdg, 0, BT5_bank] call bridge_fnc_orient) params ["_dir", "_up"];
    BT5_jet setPosASL _pos;
    BT5_jet setVectorDirAndUp [_dir, _up];
    BT5_jet setVelocity _vel;
}];

systemChat format ["Test 5 running: hidden=%1. Lock it with the Titan. BT5_stop = true to end.", BT5_hide];
