/*
    Phase 0 / Test 4: does a LOCAL proxy jet look smooth when it's driven by
    jittery 30 Hz network-style updates, and do its animations still work?

    No extension needed: this script fakes the packets itself (30 Hz, 20-60 ms
    random latency, 5% dropped) from a perfect circle, so it can also measure
    how far the displayed jet is from the true position.

    Run (single player, Eden preview, any map, stand in an open area):
        1. Put this file and bridge_fnc_orient.sqf in the mission folder.
        2. Debug console -> LOCAL EXEC:
               BT4_sim = false; [] execVM "test4_proxy_smooth.sqf";
        3. Watch the jet circle overhead (2 km radius, 500 m AGL, 150 m/s).
           The hint shows average and max position error.
        4. Run again with  BT4_sim = true;  and compare.
        Optional: BT4_class = "<your A-10C mod class>"; before execVM.
        Stop:  BT4_stop = true;

    Report: avg/max error for sim false and true, whether it looks smooth,
    whether the gear moves (it toggles every 10 s), whether there's engine sound.
*/
if (isNil "bridge_fnc_orient") then {
    bridge_fnc_orient = compile preprocessFileLineNumbers "bridge_fnc_orient.sqf";
};
if (!isNil "BT4_eh") then {
    removeMissionEventHandler ["EachFrame", BT4_eh];
    if (!isNull BT4_veh) then { deleteVehicle BT4_veh };
};

BT4_stop = false;
if (isNil "BT4_sim")   then { BT4_sim = false };
if (isNil "BT4_class") then { BT4_class = "B_Plane_CAS_01_dynamicLoadout_F" };

BT4_R = 2000; BT4_V = 150; BT4_AGL = 500;
BT4_center = getPosASL player;
BT4_baseZ  = (BT4_center select 2) + BT4_AGL;
BT4_bank   = atan ((BT4_V * BT4_V) / (BT4_R * 9.81));   // coordinated right turn
BT4_omegaDeg = (BT4_V / BT4_R) * 57.2958;               // deg per second

// True state at time t: [posASL, vel, hdg, pitch, bank]
BT4_truth = {
    params ["_t"];
    private _a = BT4_omegaDeg * _t;
    private _pos = [(BT4_center select 0) + BT4_R * sin _a, (BT4_center select 1) + BT4_R * cos _a, BT4_baseZ];
    private _vel = [BT4_V * cos _a, -BT4_V * sin _a, 0];
    private _hdg = ((_vel select 0) atan2 (_vel select 1) + 360) mod 360;
    [_pos, _vel, _hdg, 0, BT4_bank]
};

BT4_veh = BT4_class createVehicleLocal (ASLToAGL BT4_center vectorAdd [0, 0, BT4_AGL]);
BT4_veh allowDamage false;
BT4_veh enableSimulation BT4_sim;
BT4_veh engineOn true;

BT4_t0 = diag_tickTime;
BT4_nextSend = 0;            // fake sender clock (seconds since t0)
BT4_inflight = [];           // [arrivalTime, sentTime, state]
BT4_latest = [];             // [recvTime, sentTime, state]
BT4_disp = [];               // [pos]
BT4_errSum = 0; BT4_errMax = 0; BT4_frames = 0;
BT4_lastHint = 0; BT4_lastGear = 0; BT4_gearUp = true;
BT4_lastFrame = diag_tickTime;

BT4_eh = addMissionEventHandler ["EachFrame", {
    if (BT4_stop) exitWith {
        removeMissionEventHandler ["EachFrame", BT4_eh]; BT4_eh = nil;
        deleteVehicle BT4_veh; hint "Test 4 stopped";
    };
    private _now = diag_tickTime - BT4_t0;
    private _dtFrame = diag_tickTime - BT4_lastFrame;
    BT4_lastFrame = diag_tickTime;

    // ---- fake network: queue packets at 30 Hz with latency and loss ----
    while { BT4_nextSend <= _now } do {
        if (random 1 > 0.05) then {
            private _lat = 0.02 + random 0.04;
            BT4_inflight pushBack [BT4_nextSend + _lat, BT4_nextSend, [BT4_nextSend] call BT4_truth];
        };
        BT4_nextSend = BT4_nextSend + (1/30);
    };
    {
        if ((_x select 0) <= _now) then {
            if (BT4_latest isEqualTo [] || {(_x select 1) > (BT4_latest select 1)}) then {
                BT4_latest = [_x select 0, _x select 1, _x select 2];
            };
        };
    } forEach BT4_inflight;
    BT4_inflight = BT4_inflight select { (_x select 0) > _now };
    if (BT4_latest isEqualTo []) exitWith {};

    // ---- receiver: predict forward, then smooth ----
    (BT4_latest select 2) params ["_pos", "_vel", "_h", "_p", "_b"];
    // receiver doesn't know true latency: use time since arrival + an assumed 30 ms
    private _age = (_now - (BT4_latest select 0)) + 0.03;
    private _pred = _pos vectorAdd (_vel vectorMultiply _age);
    private _hPred = _h + (BT4_omegaDeg * _age);   // extrapolate heading with turn rate

    if (BT4_disp isEqualTo []) then { BT4_disp = _pred };
    private _k = 1 - exp (-_dtFrame / 0.08);       // ~80 ms smoothing
    BT4_disp = BT4_disp vectorAdd ((_pred vectorDiff BT4_disp) vectorMultiply _k);

    ([_hPred, _p, _b] call bridge_fnc_orient) params ["_dir", "_up"];
    BT4_veh setPosASL BT4_disp;
    BT4_veh setVectorDirAndUp [_dir, _up];
    BT4_veh setVelocity _vel;

    // ---- error vs truth ----
    private _err = BT4_disp vectorDistance (([_now] call BT4_truth) select 0);
    BT4_errSum = BT4_errSum + _err; BT4_frames = BT4_frames + 1;
    BT4_errMax = BT4_errMax max _err;

    if (_now - BT4_lastGear > 10) then {
        BT4_lastGear = _now;
        BT4_gearUp = !BT4_gearUp;
        BT4_veh action [["LandGear", "LandGearUp"] select BT4_gearUp, BT4_veh];
    };
    if (_now - BT4_lastHint > 0.5) then {
        BT4_lastHint = _now;
        hintSilent format ["Test 4  sim=%1\nerror avg %2 m  max %3 m\nframes %4  FPS %5\ngear commanded: %6",
            BT4_sim, (BT4_errSum / BT4_frames) toFixed 1, BT4_errMax toFixed 1,
            BT4_frames, round diag_fps, ["DOWN", "UP"] select BT4_gearUp];
    };
}];

systemChat format ["Test 4 running: %1, simulation %2. BT4_stop = true to end.", BT4_class, BT4_sim];
