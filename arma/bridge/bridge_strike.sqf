/*
    bridge_strike.sqf  -  where a DCS weapon really hits in Arma. Run by bridge_init.sqf (server).

    DCS sends a point, its height above DCS ground, and the weapon's velocity there. DCS doesn't
    have Arma's houses, so the point itself may be past the wall the weapon should have hit.
    The line is what matters: go back along it, then follow it forward until it meets something
    in Arma (wall, window, roof, vehicle, man, ground). That is where it goes off, pointing
    the way it was flying.

    No DLL needed: first-night job 16 tests it alone.
*/

// two directions at right angles to _dir (side, up)
bridge_fnc_perp = {
    params ["_dir"];
    private _ref = [[0, 0, 1], [0, 1, 0]] select (abs (_dir select 2) > 0.99);
    private _side = vectorNormalized (_dir vectorCrossProduct _ref);
    [_side, _side vectorCrossProduct _dir]
};

// Returns [hit point ASL, direction, object hit (objNull = ground), height above ground].
// _off: [side, up] metres, moves the whole line sideways (gun scatter).
bridge_fnc_strikeLine = {
    params ["_x", "_y", ["_h", 0], ["_vel", [0, 0, 0]], ["_off", [0, 0]]];
    private _dir = if (vectorMagnitude _vel < 1) then { [0, 0, -1] } else { vectorNormalized _vel };
    if ((_dir select 2) > -0.02) then {                       // level or climbing: never aim at the sky
        _dir = vectorNormalized [_dir select 0, _dir select 1, -0.02];
    };
    private _p = [_x, _y, 0];
    _p set [2, (getTerrainHeightASL _p) + (_h max 0)];
    if !(_off isEqualTo [0, 0]) then {
        ([_dir] call bridge_fnc_perp) params ["_side", "_up"];
        _p = _p vectorAdd (_side vectorMultiply (_off select 0)) vectorAdd (_up vectorMultiply (_off select 1));
    };
    private _down = -(_dir select 2);
    // start about 40 m up the line, but not so far that a hill in between gets in the way
    private _back = ((40 / _down) max 60) min 300;
    private _from = _p vectorDiff (_dir vectorMultiply _back);
    private _aim = _p vectorAdd [0, 0, 2];
    while { _back > 10 && { terrainIntersectASL [_from, _aim] } } do {
        _back = _back / 2;
        _from = _p vectorDiff (_dir vectorMultiply _back);
    };
    private _on = ((1.5 * (_h max 0) / _down) max 60) min 500;
    private _to = _p vectorAdd (_dir vectorMultiply _on);
    private _ignore = missionNamespace getVariable ["bridge_shadowJet", objNull];
    private _ignore2 = missionNamespace getVariable ["bridge_proxy", objNull];
    private _hits = lineIntersectsSurfaces [_from, _to, _ignore, _ignore2, true, 1, "GEOM", "FIRE"];
    private _hit = _p;
    private _obj = objNull;
    if (_hits isEqualTo []) then {
        // nothing on the line (it only skims the ground): the ground below the point DCS gave
        _hit = [_p select 0, _p select 1, 0];
        _hit set [2, getTerrainHeightASL _hit];
    } else {
        (_hits select 0) params ["_pos", "", "_o", "_parent"];
        _hit = _pos;
        _obj = [_o, _parent] select (isNull _o);
    };
    [_hit, _dir, _obj, (_hit select 2) - (getTerrainHeightASL _hit)]
};

// Put _ammo on that line. Returns the strikeLine result.
// Missiles, rockets and bombs that need distance to arm would be duds this close, so they are set
// off at the surface. Everything else flies the last few metres and hits on its own.
bridge_fnc_strike = {
    params ["_ammo", "_x", "_y", ["_h", 0], ["_vel", [0, 0, 0]], ["_off", [0, 0]]];
    private _line = [_x, _y, _h, _vel, _off] call bridge_fnc_strikeLine;
    _line params ["_hit", "_dir"];
    private _cfg = configFile >> "CfgAmmo" >> _ammo;
    private _bullet = (toLower getText (_cfg >> "simulation")) == "shotbullet";
    private _arms = !_bullet && { getNumber (_cfg >> "fuseDistance") > 3 };   // VERIFY per class: job 16
    private _gap = [[3, 0.3] select _arms, 10] select _bullet;
    private _speed = (vectorMagnitude _vel) max 50;
    private _pos = _hit vectorDiff (_dir vectorMultiply _gap);
    private _o = createVehicle [_ammo, ASLToAGL _pos, [], 0, "CAN_COLLIDE"];
    _o setPosASL _pos;
    _o setVectorDirAndUp [_dir, ([_dir] call bridge_fnc_perp) select 1];
    _o setVelocity (_dir vectorMultiply _speed);
    private _jet = missionNamespace getVariable ["bridge_shadowJet", objNull];
    if (!isNull _jet) then { _o setShotParents [_jet, driver _jet]; };
    if (_arms) then { triggerAmmo _o; };
    _line
};

// ------------------------------------------------------------------ turret guns (AH-64D)
// The 30 mm points where the gunner looks. DCS sends the turret's angles relative to the
// airframe (jet message gaz/gel, from ArmaBridgeExport.lua); these turn them into a barrel
// line and then into the point where a round fired along it comes down.

// Barrel direction in Arma's frame. _h, _p, _b: airframe heading, pitch, bank (Arma degrees,
// as in bridge_jetState); _az right of the nose, _el up from it, degrees.
bridge_fnc_turretDir = {
    params ["_h", "_p", "_b", "_az", "_el"];
    ([_h, _p, _b] call bridge_fnc_orient) params ["_fwd", "_up"];
    private _right = _fwd vectorCrossProduct _up;
    vectorNormalized (((_fwd vectorMultiply ((cos _el) * (cos _az))) vectorAdd (_right vectorMultiply ((cos _el) * (sin _az)))) vectorAdd (_up vectorMultiply (sin _el)))
};

// Fly a round from _from (ASL) along _dir at _v0 m/s plus the aircraft's velocity, with gravity
// and the Arma ammo's own drag (CfgAmmo airFriction: deceleration = airFriction * speed^2), so it
// drops the way that Arma round would. DCS aims the barrel above the sight line to allow for drop,
// so following the barrel in a straight line would land long. Stops at the first terrain it meets.
// Returns [impact ASL, velocity there, flight time] or [] if nothing within _maxT seconds.
bridge_fnc_gunPath = {
    params ["_from", "_dir", "_v0", ["_heliVel", [0, 0, 0]], ["_ammo", ""], ["_maxT", 6], ["_dt", 0.05]];
    private _af = if (_ammo == "") then { 0 } else { -(abs (getNumber (configFile >> "CfgAmmo" >> _ammo >> "airFriction"))) };
    private _v = (_dir vectorMultiply _v0) vectorAdd _heliVel;
    private _p = _from;
    private _t = 0;
    private _out = [];
    while { _t < _maxT && { _out isEqualTo [] } } do {
        private _q = _p vectorAdd (_v vectorMultiply _dt);
        private _hit = terrainIntersectAtASL [_p, _q];
        if !(_hit isEqualTo [0, 0, 0]) then {
            _out = [_hit, _v, _t + _dt * ((_p distance _hit) / ((_p distance _q) max 0.001))];
        } else {
            _v = (_v vectorAdd (_v vectorMultiply (_af * (vectorMagnitude _v) * _dt))) vectorAdd [0, 0, -9.81 * _dt];
            _p = _q;
            _t = _t + _dt;
        };
    };
    _out
};
