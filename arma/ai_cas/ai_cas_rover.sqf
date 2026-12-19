/*
    ai_cas_rover.sqf  -  the pilot's pod and the ISR drone as ROVER feeds, with targeting-pod symbology.

    In cTab (cTab 1erGTD, checked against its source, github.com/jetelain/cTab):
      - the ISR drone is a real UAV on your side, so it is already on cTab's UAV page;
      - the pilot's pod shows up on cTab's helmet-cam page as "HOG 11 TGP": an invisible stand-in carries
        cTab's helmet-cam item (ItemcTabHCam) and, while that feed is open, this script flies cTab's camera
        where the pod looks (position, aim, zoom, TV / white hot / black hot).
    Both cTab videos and the Ctrl+T window get the same symbology, laid out like a Sniper / Litening pod page
    as shown in public material and DCS (game-level, no real software):
        top left     CCD or IR, WHT / BHT, TGP A-G, track mode (AREA / POINT / INR)
        top centre   WIDE / NARO and magnification
        top right    LSS [code] while searching for your laser, LST [code] once it has your spot;
                     the drone shows L (flashing) while it lases or sparkles; the N marker shows north
        left         pod azimuth (L/R of the nose) and elevation
        centre       crosshairs with a gap; in WIDE, brackets show what NARO would see
        bottom       slant range (NM), target elevation (ft), crosshair grid, time, own altitude
    UNTESTED IN GAME: the camera takeover depends on cTab's helmet-cam code (cTabHcams); first-night test pack.
*/

// ------------------------------------------------------------ server: what the pod is doing, for the symbology
if (isServer) then {
    [] spawn {
        while { true } do {
            sleep 1;
            if (isNil "aicas_plane" || { isNull aicas_plane }) then { continue };
            private _t = missionNamespace getVariable ["aicas_task", createHashMap];
            private _mark = _t getOrDefault ["mark.type", ""];
            private _code = _t getOrDefault ["mark.code", 0];
            private _spot = false;
            if (_mark == "laser" && { !isNil "aicas_sensor" } && { !isNil "aicas_fnc_spotNear" }) then {
                _spot = !isNull (([aicas_sensor] call aicas_fnc_spotNear) select 0);
            };
            private _track = if (!isNil "aicas_capture" && { !isNull aicas_capture }) then { "POINT" } else { ["AREA", "INR"] select ((missionNamespace getVariable ["aicas_state", ""]) in ["HOLDING", "RTB", ""]) };
            private _info = [missionNamespace getVariable ["aicas_state", ""], [_mark, _code], _spot, _track];
            if ((missionNamespace getVariable ["aicas_podInfo", []]) isNotEqualTo _info) then { aicas_podInfo = _info; publicVariable "aicas_podInfo" };

            // the cTab stand-in: rides with the jet, invisible, carries the helmet-cam item
            if (isClass (configFile >> "CfgWeapons" >> "ItemcTabHCam") && { alive aicas_plane }) then {
                if (isNil "aicas_podHost" || { isNull aicas_podHost } || { !alive aicas_podHost }) then {
                    private _side = if (!isNil "aicas_fnc_side") then { call aicas_fnc_side } else { west };
                    private _g = createGroup [_side, true];
                    aicas_podHost = _g createUnit [["B_Pilot_F", "B_Soldier_F"] select !(isClass (configFile >> "CfgVehicles" >> "B_Pilot_F")), [0, 0, 0], [], 0, "CAN_COLLIDE"];
                    removeAllWeapons aicas_podHost;
                    aicas_podHost addItem "ItemcTabHCam";
                    aicas_podHost allowDamage false;
                    aicas_podHost disableAI "ALL";
                    aicas_podHost setCaptive true;
                    hideObjectGlobal aicas_podHost;
                    aicas_podHost enableSimulationGlobal false;
                    _g setGroupIdGlobal ["HOG 11 TGP"];
                    publicVariable "aicas_podHost";
                    [aicas_podHost, "HOG 11 TGP"] remoteExec ["setName", 0, aicas_podHost];
                };
                aicas_podHost setPosASL ((getPosASL aicas_plane) vectorAdd [0, 0, -3]);
            };
        };
    };
};

if (!hasInterface) exitWith {};

// ------------------------------------------------------------ symbology (client)
aicas_fnc_symCreate = {
    // controls for one video rectangle; _grp: the controls group the video sits in (or controlNull)
    params ["_d", "_rect", ["_grp", controlNull]];
    _rect params ["_x0", "_y0", "_w", "_h"];
    private _mk = {
        params ["_cls"];
        if (isNull _grp) then { _d ctrlCreate [_cls, -1] } else { _d ctrlCreate [_cls, -1, _grp] }
    };
    private _txt = {
        params ["_px", "_py", "_ww", "_hh"];
        private _c = ["RscStructuredText"] call _mk;
        _c ctrlSetPosition [_x0 + _w * _px, _y0 + _h * _py, _w * _ww, _h * _hh];
        _c ctrlCommit 0;
        _c
    };
    private _bar = {
        params ["_px", "_py", "_ww", "_hh"];
        private _c = ["RscText"] call _mk;
        _c ctrlSetPosition [_x0 + _w * _px, _y0 + _h * _py, (_w * _ww) max 0.0015, (_h * _hh) max 0.0015];
        _c ctrlSetBackgroundColor [1, 1, 1, 0.9];
        _c ctrlCommit 0;
        _c
    };
    private _s = createHashMap;
    _s set ["rect", _rect];
    _s set ["tl", [0.02, 0.02, 0.3, 0.3] call _txt];
    _s set ["tc", [0.35, 0.02, 0.3, 0.1] call _txt];
    _s set ["tr", [0.66, 0.02, 0.32, 0.2] call _txt];
    _s set ["lm", [0.02, 0.42, 0.25, 0.16] call _txt];
    _s set ["bl", [0.02, 0.84, 0.3, 0.15] call _txt];
    _s set ["bc", [0.3, 0.9, 0.4, 0.09] call _txt];
    _s set ["br", [0.68, 0.84, 0.3, 0.15] call _txt];
    _s set ["n", [0, 0, 0.05, 0.06] call _txt];
    // crosshairs with a gap in the middle
    _s set ["cross", [
        [0.30, 0.5, 0.16, 0], [0.54, 0.5, 0.16, 0], [0.5, 0.26, 0, 0.18], [0.5, 0.56, 0, 0.18]
    ] apply { _x call _bar }];
    // NARO brackets (four corners, two bars each)
    _s set ["brk", [0, 1, 2, 3, 4, 5, 6, 7] apply { [0, 0, 0, 0] call _bar }];
    _s
};

aicas_fnc_symDelete = {
    params ["_s"];
    if (isNil "_s" || { !(_s isEqualType createHashMap) }) exitWith {};
    { private _v = _s get _x; if (_v isEqualType controlNull) then { ctrlDelete _v } else { if (_v isEqualType []) then { { if (_x isEqualType controlNull) then { ctrlDelete _x } } forEach _v } } } forEach (keys _s);
};

aicas_fnc_symUpdate = {
    // _src 1 pod, 2 drone; _from: camera position (ASL); _pt: crosshairs (ASL); _fov; _mode PiP mode
    params ["_s", "_src", "_from", "_pt", "_fov", "_mode", ["_host", objNull]];
    (_s get "rect") params ["_x0", "_y0", "_w", "_h"];
    private _mono = { format ["<t font='EtelkaMonospacePro' size='%1' color='#f2f2f2' shadow='2'>%2</t>", 0.62 * (_h / 0.4) min 0.9, _this] };
    private _info = missionNamespace getVariable ["aicas_podInfo", ["", ["", 0], false, "AREA"]];
    _info params ["_state", "_markInfo", "_spot", "_track"];
    _markInfo params ["_mark", "_code"];
    private _ir = _mode in [2, 7];
    private _tl = [["CCD", "IR"] select _ir, ["", ["WHT", "BHT"] select (_mode == 7)] select _ir, ["TGP A-G", "UAV EO/IR"] select (_src == 2), [_track, "AREA"] select (_src == 2)];
    (_s get "tl") ctrlSetStructuredText parseText ((_tl select { _x != "" }) joinString "<br/>" call _mono);
    private _mag = 0.75 / (_fov max 0.01);
    (_s get "tc") ctrlSetStructuredText parseText (format ["<t align='center'>%1  %2x</t>", ["WIDE", "NARO"] select (_fov < 0.1), _mag toFixed 1] call _mono);
    private _tr = "";
    if (_src == 1 && { _mark == "laser" } && { _code > 0 }) then { _tr = format ["%1 %2", ["LSS", "LST"] select _spot, _code] };
    if (_src == 2 && { (missionNamespace getVariable ["isr_sparkle", false]) || { missionNamespace getVariable ["isr_snake", false] } }) then {
        _tr = ["", "L"] select ((floor (time * 2)) mod 2 == 0);
    };
    (_s get "tr") ctrlSetStructuredText parseText (format ["<t align='right'>%1</t>", _tr] call _mono);
    // pod line of sight relative to the nose
    private _rel = 0; private _el = 0;
    if (!isNull _host) then {
        _rel = ((((_from getDir _pt) - getDir _host) + 540) mod 360) - 180;
        private _dv = _pt vectorDiff _from;
        _el = (_dv select 2) atan2 (vectorMagnitude [_dv select 0, _dv select 1, 0]);
    };
    (_s get "lm") ctrlSetStructuredText parseText (format ["AZ %1 %2<br/>EL %3", (round abs _rel) toFixed 0, ["R", "L"] select (_rel < 0), round _el] call _mono);
    private _slantNm = (_from vectorDistance _pt) / 1852;
    (_s get "bl") ctrlSetStructuredText parseText (format ["RNG %1<br/>ELEV %2", _slantNm toFixed 1, round (((_pt select 2) max 0) * 3.281)] call _mono);
    (_s get "bc") ctrlSetStructuredText parseText (format ["<t align='center'>%1</t>", mapGridPosition (ASLToAGL _pt)] call _mono);
    (_s get "br") ctrlSetStructuredText parseText (format ["<t align='right'>%1L<br/>ALT %2</t>", [dayTime, "HH:MM:SS"] call BIS_fnc_timeToString, round (((_from select 2)) * 3.281)] call _mono);
    // the N marker orbits the centre: where north is on the picture
    private _hd = _from getDir _pt;
    private _a = -_hd;
    private _nx = 0.86 + 0.06 * sin _a; private _ny = 0.2 - 0.08 * cos _a;
    private _n = _s get "n";
    _n ctrlSetPosition [_x0 + _w * _nx, _y0 + _h * _ny, _w * 0.05, _h * 0.06];
    _n ctrlSetStructuredText parseText ("N" call _mono);
    _n ctrlCommit 0;
    // NARO brackets while in WIDE
    private _k = if (_fov >= 0.1) then { (0.07 / _fov) min 0.9 } else { 0 };
    private _brk = _s get "brk";
    if (_k > 0) then {
        private _hx = 0.5 * _k; private _hy = 0.5 * _k; private _l = 0.05;
        {
            _x params ["_i", "_bx", "_by", "_bw", "_bh"];
            private _c = _brk select _i;
            _c ctrlSetPosition [_x0 + _w * _bx, _y0 + _h * _by, (_w * _bw) max 0.0015, (_h * _bh) max 0.0015];
            _c ctrlShow true; _c ctrlCommit 0;
        } forEach [
            [0, 0.5 - _hx, 0.5 - _hy, _l, 0], [1, 0.5 - _hx, 0.5 - _hy, 0, _l],
            [2, 0.5 + _hx - _l, 0.5 - _hy, _l, 0], [3, 0.5 + _hx, 0.5 - _hy, 0, _l],
            [4, 0.5 - _hx, 0.5 + _hy, _l, 0], [5, 0.5 - _hx, 0.5 + _hy - _l, 0, _l],
            [6, 0.5 + _hx - _l, 0.5 + _hy, _l, 0], [7, 0.5 + _hx, 0.5 + _hy - _l, 0, _l]
        ];
    } else { { _x ctrlShow false } forEach _brk };
};

// ------------------------------------------------------------ cTab: fly its camera where the pod looks, draw the symbology
aicas_rover_sym = createHashMap;     // render target -> symbology
aicas_fnc_roverFindVideo = {
    // [display, control, render target] of a cTab video that's open, or []
    private _out = [];
    {
        private _d = _x;
        {
            private _t = toLower ctrlText _x;
            private _i = ["rendertarget12", "rendertarget13", "rendertarget8"] findIf { (_t find _x) >= 0 };
            if (_i >= 0 && { ctrlShown _x }) exitWith { _out = [_d, _x, ["rendertarget12", "rendertarget13", "rendertarget8"] select _i] };
        } forEach (allControls _d);
        if (_out isNotEqualTo []) exitWith {};
    } forEach (allDisplays select { !isNull _x && { _x != findDisplay 46 } && { _x != findDisplay 12 } });
    _out
};

if (isClass (configFile >> "CfgWeapons" >> "ItemcTabHCam")) then {
    aicas_rover_eh = addMissionEventHandler ["EachFrame", {
        // pod on the helmet-cam page
        private _podOpen = !isNil "cTabHcams" && { !isNil "aicas_podHost" } && { (cTabHcams param [2, objNull]) isEqualTo aicas_podHost };
        if (_podOpen && { !isNil "aicas_plane" } && { !isNil "aicas_sensor" }) then {
            private _cam = cTabHcams select 0;
            private _from = (getPosASL aicas_plane) vectorAdd [0, 0, -2.5];
            detach _cam;
            _cam setPosASL _from;
            _cam camSetTarget (ASLToAGL aicas_sensor);
            _cam camSetFov (missionNamespace getVariable ["aicas_fov", 0.3]);
            _cam camCommit 0;
            private _m = missionNamespace getVariable ["aicas_pipMode", 0];
            { _x setPiPEffect [_m] } forEach ["rendertarget12", "rendertarget13"];
        };
        // symbology over whichever cTab video is open (throttled lookup)
        if (diag_frameNo mod 15 == 0) then { aicas_rover_vid = call aicas_fnc_roverFindVideo };
        private _v = missionNamespace getVariable ["aicas_rover_vid", []];
        if (_v isEqualTo []) exitWith {
            { [_y] call aicas_fnc_symDelete } forEach aicas_rover_sym; aicas_rover_sym = createHashMap;
        };
        _v params ["_d", "_ctl", "_rt"];
        private _isUav = _rt == "rendertarget8";
        if (!_isUav && { !_podOpen }) exitWith {};      // someone's real helmet cam: no pod symbology
        private _s = aicas_rover_sym getOrDefault [_rt, createHashMap];
        if (count _s == 0 || { ((_s get "tl") isEqualTo controlNull) } || { isNull (_s get "tl") }) then {
            _s = [_d, ctrlPosition _ctl, ctrlParentControlsGroup _ctl] call aicas_fnc_symCreate;
            aicas_rover_sym set [_rt, _s];
        };
        if (_isUav) then {
            if (isNil "isr_uav" || { isNull isr_uav } || { isNil "isr_point" }) exitWith {};
            [_s, 2, getPosASL isr_uav, isr_point, 0.12, 2, isr_uav] call aicas_fnc_symUpdate;
        } else {
            [_s, 1, (getPosASL aicas_plane) vectorAdd [0, 0, -2.5], aicas_sensor, missionNamespace getVariable ["aicas_fov", 0.3], missionNamespace getVariable ["aicas_pipMode", 0], aicas_plane] call aicas_fnc_symUpdate;
        };
    }];
};
