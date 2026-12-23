/*
    Phase 0 / Test 6: real network path. fake_dcs.py -> UDP -> bridge_x64.dll ->
    ExtensionCallback -> local proxy jet, with the same smoothing as Test 4.

    Needs: the bridge mod loaded (see README), BattlEye OFF, fake_dcs.py running.
    Run (single player, Eden preview):
        1. Put this file and bridge_fnc_orient.sqf in the mission folder.
        2. Debug console -> LOCAL EXEC:   [] execVM "test6_extension.sqf";
        3. Start  python fake_dcs.py --cx <x> --cy <y>  with your position.
        Stop: BT6_stop = true;

    Report: packets/s in the hint (want ~30), age_ms (want under 10 ms on the
    same PC), bad count (want 0), and whether the jet looks as smooth as Test 4.
*/
if (isNil "bridge_fnc_orient") then {
    bridge_fnc_orient = compile preprocessFileLineNumbers "bridge_fnc_orient.sqf";
};
if (!isNil "BT6_eh") then {
    removeMissionEventHandler ["EachFrame", BT6_eh];
    removeMissionEventHandler ["ExtensionCallback", BT6_cbEh];
    if (!isNull BT6_veh) then { deleteVehicle BT6_veh };
};
BT6_stop = false;
// Run once per aircraft: BT6_heli = true shows the Apache stand-in (start fake_dcs.py with --heli too).
if (isNil "BT6_heli") then { BT6_heli = false };
BT6_class = if (!isNil "BT6_userClass") then { BT6_userClass } else { if (BT6_heli) then { (["RHS_AH64D", "B_Heli_Attack_01_dynamicLoadout_F"] select { isClass (configFile >> "CfgVehicles" >> _x) }) param [0, "B_Heli_Attack_01_dynamicLoadout_F"] } else { "B_Plane_CAS_01_dynamicLoadout_F" } };

private _ver = "bridge" callExtension ["version", []];
systemChat format ["bridge version: %1", _ver];
if ((_ver select 0) == "") exitWith {
    hint "bridge extension not loaded. Check the @bridge mod, BattlEye off, and the RPT log.";
};
private _start = "bridge" callExtension ["start", [49500]];
systemChat format ["start: %1", _start];

BT6_latest = [];       // parsed packet
BT6_recvAt = 0;        // diag_tickTime at arrival
BT6_count = 0; BT6_rateCount = 0; BT6_rate = 0; BT6_rateT = diag_tickTime;
BT6_lastSeq = -1; BT6_outOfOrder = 0;
BT6_disp = [];
BT6_veh = objNull;
BT6_lastFrame = diag_tickTime; BT6_lastHint = 0;

BT6_cbEh = addMissionEventHandler ["ExtensionCallback", {
    params ["_name", "_function", "_data"];
    if (_name != "bridge" || {_function != "jet"}) exitWith {};
    private _pkt = parseSimpleArray _data;
    private _seq = _pkt select 0;
    if (_seq <= BT6_lastSeq) exitWith { BT6_outOfOrder = BT6_outOfOrder + 1 };
    BT6_lastSeq = _seq;
    BT6_latest = _pkt;
    BT6_recvAt = diag_tickTime;
    BT6_count = BT6_count + 1;
    BT6_rateCount = BT6_rateCount + 1;
}];

BT6_eh = addMissionEventHandler ["EachFrame", {
    if (BT6_stop) exitWith {
        removeMissionEventHandler ["EachFrame", BT6_eh]; BT6_eh = nil;
        removeMissionEventHandler ["ExtensionCallback", BT6_cbEh];
        "bridge" callExtension ["stop", []];
        if (!isNull BT6_veh) then { deleteVehicle BT6_veh };
        hint "Test 6 stopped";
    };
    private _dtFrame = diag_tickTime - BT6_lastFrame;
    BT6_lastFrame = diag_tickTime;
    if (diag_tickTime - BT6_rateT >= 1) then {
        BT6_rate = BT6_rateCount; BT6_rateCount = 0; BT6_rateT = diag_tickTime;
    };
    if (BT6_latest isEqualTo []) exitWith {
        hintSilent "Test 6: waiting for packets... is fake_dcs.py running?";
    };

    BT6_latest params ["_seq", "_x", "_y", "_agl", "_h", "_p", "_b", "_vel", "_ageMs"];
    if (isNull BT6_veh) then {
        BT6_veh = BT6_class createVehicleLocal [_x, _y, _agl];
        BT6_veh allowDamage false;
        BT6_veh enableSimulation false;
        BT6_veh engineOn true;
    };

    // age = time since arrival + measured network age from the DLL
    private _age = (diag_tickTime - BT6_recvAt) + (_ageMs / 1000);
    private _pos = [_x, _y, 0];
    _pos set [2, (getTerrainHeightASL _pos) + _agl];
    private _pred = _pos vectorAdd (_vel vectorMultiply _age);
    _pred set [2, (getTerrainHeightASL _pred) + _agl];

    if (BT6_disp isEqualTo []) then { BT6_disp = _pred };
    private _k = 1 - exp (-_dtFrame / 0.08);
    BT6_disp = BT6_disp vectorAdd ((_pred vectorDiff BT6_disp) vectorMultiply _k);

    ([_h, _p, _b] call bridge_fnc_orient) params ["_dir", "_up"];
    BT6_veh setPosASL BT6_disp;
    BT6_veh setVectorDirAndUp [_dir, _up];
    BT6_veh setVelocity _vel;

    if (diag_tickTime - BT6_lastHint > 0.5) then {
        BT6_lastHint = diag_tickTime;
        private _stats = ("bridge" callExtension ["stats", []]) select 0;
        hintSilent format ["Test 6\npackets/s %1   total %2\nage_ms %3   out-of-order %4\nDLL [rx,bad,fwd] %5\nFPS %6",
            BT6_rate, BT6_count, _ageMs toFixed 1, BT6_outOfOrder, _stats, round diag_fps];
    };
}];
