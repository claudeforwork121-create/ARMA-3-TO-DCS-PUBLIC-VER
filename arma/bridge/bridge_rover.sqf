// bridge_rover.sqf: the ROVER screen. The DCS pilot's pod (A-10C) or TADS (AH-64D) picture, live,
// for the people on the ground (docs/design/rover.md). Loaded by bridge_init.sqf on every machine.
//
//   pilot's PC: rover/rover_feed.py grabs the pod MFD -> small JPEGs -> the bridge DLL (rover.json)
//   server:     the DLL passes each frame as base64 pieces ("rover" callback); bridge_fnc_roverPiece
//               puts them together and sends the frame only to the players who have the screen open
//   client:     in cTab (the main way): the pod is a helmet-cam feed, "<pilot> TGP" (A-10C) or
//               "<pilot> TADS" (AH-64D). Opening it flies cTab's camera from the jet to where the DCS
//               sight looks in Arma, in white hot; while the real DCS picture arrives, a web-browser
//               control (LH_RoverBrowser, type 106) sits over cTab's video and shows it instead.
//               Without cTab: a stand-alone screen from the scroll wheel shows rover.html.
//
// VERIFY in game: CT_WEBBROWSER on the stable branch; LoadFile of the page from the mod and from a
// mission folder; how big a string remoteExecCall carries comfortably; ExecJS with ~15 kB of text;
// a browser control created inside cTab's tablet dialog stays on top of its video and moves with it.

// ---------------------------------------------------------------- server: put the pieces together
// bridge_roverBuf: [seq, pieces, w, h, [piece strings]] for the frame being collected
bridge_roverBuf = [-1, 0, 0, 0, []];
bridge_roverViewers = [];       // clientOwner of every player with the screen open
bridge_roverLast = 0;           // time the last whole frame arrived (for "NO SIGNAL")

// one callback [seq, i, n, w, h, "b64"]; returns [seq, w, h, "whole b64"] when the frame is complete,
// else []. A piece of a newer frame drops an unfinished older one (only the newest picture matters).
bridge_fnc_roverPiece = {
    params ["_d"];
    _d params [["_seq", -1], ["_i", -1], ["_n", 0], ["_w", 0], ["_h", 0], ["_s", ""]];
    if (_n < 1 || { _n > 64 } || { _i < 0 } || { _i >= _n } || { _s isEqualTo "" }) exitWith { [] };
    bridge_roverBuf params ["_bseq"];
    if (_seq != _bseq) then {
        private _parts = [];
        _parts resize _n;
        bridge_roverBuf = [_seq, _n, _w, _h, _parts];
    };
    private _parts = bridge_roverBuf select 4;
    if (_n != count _parts) exitWith { [] };
    _parts set [_i, _s];
    if ({ isNil "_x" } count _parts > 0) exitWith { [] };
    bridge_roverBuf = [-1, 0, 0, 0, []];
    [_seq, _w, _h, _parts joinString ""]
};

// where cTab's pod camera looks: the DCS sight's point in Arma (_look, ASL) when there is one, else
// 30 deg below the nose and 3 km out (the A-10C pod's angles may not be readable from DCS)
bridge_fnc_roverAim = {
    params ["_from", "_hdg", ["_look", []]];
    if (count _look == 3) exitWith { _look };
    _from vectorAdd [3000 * (cos 30) * (sin _hdg), 3000 * (cos 30) * (cos _hdg), -3000 * (sin 30)]
};

// a player opens or closes the screen (remoteExecCall'd to the server by the client)
bridge_fnc_roverWatch = {
    params ["_owner", "_on"];
    if (_on) then { bridge_roverViewers pushBackUnique _owner; } else { bridge_roverViewers = bridge_roverViewers - [_owner]; };
    publicVariable "bridge_roverLast";
};

if (isServer) then {
    // cTab: a hidden stand-in under the DCS jet carries cTab's helmet-cam item, so the pod is on every
    // tablet's helmet-cam page; bridge_podLook is where the DCS sight meets the Arma ground
    bridge_podHost = objNull;
    bridge_podLook = [];
    [] spawn {
        private _ctab = isClass (configFile >> "CfgWeapons" >> "ItemcTabHCam");
        private _tick = 0;
        private _lostAt = -1;
        while { true } do {
            sleep 0.2;
            _tick = _tick + 1;
            private _st = missionNamespace getVariable ["bridge_jetState", []];
            private _have = count _st > 12 && { time - (_st select 12) < 30 };
            private _look = [];
            if (_have && { !isNil "bridge_fnc_turretDir" }) then {
                (missionNamespace getVariable ["bridge_sight", [0, 0, false, -1e9]]) params ["_az", "_el", "", "_t"];
                if (time - _t < (bridge_cfg getOrDefault ["sight_stale_s", 1]) && { (missionNamespace getVariable ["bridge_calOk", true]) || { bridge_cfg getOrDefault ["trust_stale_cal", false] } }) then {
                    private _from = [_st, [_st] call bridge_fnc_age] call bridge_fnc_predict;
                    private _dir = [_st select 4, _st select 5, _st select 6, _az, _el] call bridge_fnc_turretDir;
                    private _pt = terrainIntersectAtASL [_from, _from vectorAdd (_dir vectorMultiply 15000)];
                    if (_pt isNotEqualTo [0, 0, 0]) then { _look = _pt; };
                };
            };
            if (_look isNotEqualTo [] || { bridge_podLook isNotEqualTo [] }) then { bridge_podLook = _look; publicVariable "bridge_podLook"; };
            if (!_ctab || { _tick mod 5 != 0 }) then { continue };
            if (_have) then {
                _lostAt = -1;
                private _rot = [missionNamespace getVariable ["bridge_airframe", ""]] call bridge_fnc_isRotary;
                private _name = format ["%1 %2", bridge_cfg getOrDefault ["rover_callsign", missionNamespace getVariable ["bridge_pilotName", "DCS"]], ["TGP", "TADS"] select _rot];
                if (isNull bridge_podHost || { (bridge_podHost getVariable ["bridge_name", ""]) != _name }) then {
                    if (!isNull bridge_podHost) then { private _g = group bridge_podHost; deleteVehicle bridge_podHost; deleteGroup _g; };
                    private _g = createGroup [bridge_cfg getOrDefault ["rover_side", west], true];
                    private _u = _g createUnit [["B_Pilot_F", "B_Soldier_F"] select !(isClass (configFile >> "CfgVehicles" >> "B_Pilot_F")), [0, 0, 0], [], 0, "CAN_COLLIDE"];
                    removeAllWeapons _u;
                    _u addItem "ItemcTabHCam";
                    _u allowDamage false;
                    _u disableAI "ALL";
                    _u setCaptive true;
                    hideObjectGlobal _u;
                    _u enableSimulationGlobal false;
                    _u setVariable ["bridge_name", _name];
                    _g setGroupIdGlobal [_name];
                    [_u, _name] remoteExec ["setName", 0, _u];
                    bridge_podHost = _u;
                    publicVariable "bridge_podHost";
                    ["ROVER_CTAB", [["feed", _name]]] call bridge_log;
                };
                bridge_podHost setPosASL (([_st, [_st] call bridge_fnc_age] call bridge_fnc_predict) vectorAdd [0, 0, -3]);
            } else {
                if (_lostAt < 0) then { _lostAt = time; };
                if (!isNull bridge_podHost && { time - _lostAt > 30 }) then {
                    private _g = group bridge_podHost; deleteVehicle bridge_podHost; deleteGroup _g;
                    bridge_podHost = objNull; publicVariable "bridge_podHost";
                };
            };
        };
    };
    addMissionEventHandler ["PlayerDisconnected", {
        params ["", "", "", "", "_owner"];
        bridge_roverViewers = bridge_roverViewers - [_owner];
    }];
    // called from bridge_init.sqf's ExtensionCallback for "rover"
    bridge_fnc_roverIn = {
        params ["_d"];
        private _f = [_d] call bridge_fnc_roverPiece;
        if (count _f == 0) exitWith {};
        bridge_roverLast = time;
        if (count bridge_roverViewers == 0) exitWith {};
        _f remoteExecCall ["bridge_fnc_roverShow", bridge_roverViewers];
    };
};

// ---------------------------------------------------------------- every screen: the device
if (hasInterface) then {
    bridge_roverCtrl = controlNull;
    // [control, [action, text]] call bridge_fnc_roverBrowser. ctrlWebBrowserAction is compiled from a
    // string so SQF-VM's parse check (which doesn't know the command) still passes in CI
    bridge_fnc_roverBrowser = compile "(_this select 0) ctrlWebBrowserAction (_this select 1)";
    bridge_roverFrameAt = -1;

    bridge_roverOverlay = controlNull;   // the real DCS picture over cTab's video
    bridge_roverWatching = false;
    bridge_roverCtab = isClass (configFile >> "CfgWeapons" >> "ItemcTabHCam");

    // tell the server whether to send this machine frames (only when something here shows them)
    bridge_fnc_roverSetWatch = {
        params ["_on"];
        if (_on isEqualTo bridge_roverWatching) exitWith {};
        bridge_roverWatching = _on;
        [clientOwner, _on] remoteExecCall ["bridge_fnc_roverWatch", 2];
    };

    // is the DCS pod the open cTab helmet-cam feed?
    bridge_fnc_roverPodOpen = {
        private _host = missionNamespace getVariable ["bridge_podHost", objNull];
        !isNull _host && { !isNil "cTabHcams" } && { (cTabHcams param [2, objNull]) isEqualTo _host }
    };

    // [display, video control] of cTab's open helmet-cam video, or []
    bridge_fnc_roverCtabVideo = {
        private _out = [];
        {
            private _d = _x;
            {
                private _t = toLower ctrlText _x;
                if (ctrlShown _x && { (_t find "rendertarget12") >= 0 || { (_t find "rendertarget13") >= 0 } }) exitWith { _out = [_d, _x]; };
            } forEach (allControls _d);
            if (_out isNotEqualTo []) exitWith {};
        } forEach (allDisplays select { !isNull _x && { _x != findDisplay 46 } && { _x != findDisplay 12 } });
        _out
    };

    bridge_fnc_roverOverlayMake = {
        private _v = call bridge_fnc_roverCtabVideo;
        if (_v isEqualTo []) exitWith {};
        _v params ["_d", "_vid"];
        private _grp = ctrlParentControlsGroup _vid;
        private _cls = bridge_cfg getOrDefault ["rover_class", "LH_RoverBrowser"];
        private _c = if (isNull _grp) then { _d ctrlCreate [_cls, -1] } else { _d ctrlCreate [_cls, -1, _grp] };
        if (isNull _c) exitWith {};
        _c ctrlSetPosition ctrlPosition _vid;
        _c ctrlCommit 0;
        private _page = bridge_cfg getOrDefault ["rover_page", ""];
        if (_page != "") then { [_c, ["LoadFile", _page]] call bridge_fnc_roverBrowser; };
        bridge_roverOverlay = _c;
    };

    bridge_fnc_roverOpen = {
        if (!isNull bridge_roverCtrl) exitWith {};
        private _disp = findDisplay 46;
        if (isNull _disp) exitWith {};
        private _c = _disp ctrlCreate [bridge_cfg getOrDefault ["rover_class", "LH_RoverBrowser"], -1];
        if (isNull _c) exitWith {
            hint "ROVER screen not available: the LH_RoverBrowser control isn't defined (load the Long Haul mod, or add the description.ext snippet from docs/design/rover.md).";
        };
        // a tablet-sized square at the bottom-right
        private _s = safeZoneH * 0.42;
        _c ctrlSetPosition [safeZoneX + safeZoneW - _s * 3 / 4 - 0.02, safeZoneY + safeZoneH - _s - 0.08, _s * 3 / 4, _s];
        _c ctrlCommit 0;
        private _page = bridge_cfg getOrDefault ["rover_page", ""];
        if (_page != "") then { [_c, ["LoadFile", _page]] call bridge_fnc_roverBrowser; };
        bridge_roverCtrl = _c;
        bridge_roverFrameAt = time;
        [true] call bridge_fnc_roverSetWatch;
        // "NO SIGNAL" when frames stop for 3 s (the pilot is off the pod, or the feed is off)
        [] spawn {
            while { !isNull bridge_roverCtrl } do {
                sleep 1;
                if (time - bridge_roverFrameAt > 3) then { [bridge_roverCtrl, ["ExecJS", "nosignal()"]] call bridge_fnc_roverBrowser; };
            };
        };
    };

    bridge_fnc_roverClose = {
        if (isNull bridge_roverCtrl) exitWith {};
        ctrlDelete bridge_roverCtrl;
        bridge_roverCtrl = controlNull;
        [call bridge_fnc_roverPodOpen] call bridge_fnc_roverSetWatch;
    };

    bridge_fnc_roverShow = {
        params ["_seq", "_w", "_h", "_b64"];
        bridge_roverFrameAt = time;
        // base64 has no quotes or backslashes, so it goes straight into the JS string
        if (!isNull bridge_roverCtrl) then {
            [bridge_roverCtrl, ["ExecJS", format ["show(%1,%2,%3,'%4')", _seq, _w, _h, _b64]]] call bridge_fnc_roverBrowser;
        };
        if (bridge_roverCtab && { call bridge_fnc_roverPodOpen }) then {
            if (isNull bridge_roverOverlay) then { call bridge_fnc_roverOverlayMake; };
            if (!isNull bridge_roverOverlay) then {
                [bridge_roverOverlay, ["ExecJS", format ["show(%1,%2,%3,'%4',true)", _seq, _w, _h, _b64]]] call bridge_fnc_roverBrowser;
            };
        };
    };

    // cTab: fly cTab's helmet-cam camera from the jet to where the DCS sight looks; keep the overlay on
    // the video while the real picture arrives, and take it off 3 s after it stops
    if (bridge_roverCtab) then {
        bridge_roverEh = addMissionEventHandler ["EachFrame", {
            private _open = call bridge_fnc_roverPodOpen;
            [_open || { !isNull bridge_roverCtrl }] call bridge_fnc_roverSetWatch;
            if (!_open) exitWith {
                if (!isNull bridge_roverOverlay) then { ctrlDelete bridge_roverOverlay; bridge_roverOverlay = controlNull; };
            };
            private _host = bridge_podHost;
            private _jet = missionNamespace getVariable ["bridge_proxy", objNull];
            private _ref = [_jet, _host] select (isNull _jet);
            private _from = (getPosASL _ref) vectorAdd [0, 0, -2.5];
            private _pt = [_from, getDir _ref, missionNamespace getVariable ["bridge_podLook", []]] call bridge_fnc_roverAim;
            private _cam = cTabHcams select 0;
            detach _cam;
            _cam setPosASL _from;
            _cam camSetTarget (ASLToAGL _pt);
            _cam camSetFov (bridge_cfg getOrDefault ["rover_fov", 0.25]);
            _cam camCommit 0;
            private _m = bridge_cfg getOrDefault ["rover_pip", 2];
            { _x setPiPEffect [_m] } forEach ["rendertarget12", "rendertarget13"];
            if (!isNull bridge_roverOverlay) then {
                if (time - bridge_roverFrameAt > 3) exitWith { ctrlDelete bridge_roverOverlay; bridge_roverOverlay = controlNull; };
                // follow cTab's video if the tablet is moved or resized (throttled)
                if (diag_frameNo mod 15 == 0) then {
                    private _v = call bridge_fnc_roverCtabVideo;
                    if (_v isEqualTo []) exitWith { ctrlDelete bridge_roverOverlay; bridge_roverOverlay = controlNull; };
                    if (ctrlPosition bridge_roverOverlay isNotEqualTo ctrlPosition (_v select 1)) then {
                        bridge_roverOverlay ctrlSetPosition ctrlPosition (_v select 1);
                        bridge_roverOverlay ctrlCommit 0;
                    };
                };
            };
        }];
    };

    // scroll-wheel stand-alone screen: when cTab isn't loaded (rover_standalone "auto"), or always (true)
    bridge_fnc_roverActions = {
        params ["_u"];
        private _cond = "isNull bridge_roverCtrl && {" + str (bridge_cfg getOrDefault ["rover_items", []]) + " call bridge_fnc_roverHas}";
        _u addAction ["<t color='#66ccff'>ROVER: watch the pod</t>", { call bridge_fnc_roverOpen; }, nil, 0.3, false, true, "", _cond];
        _u addAction ["<t color='#66ccff'>ROVER: close</t>", { call bridge_fnc_roverClose; }, nil, 0.3, false, true, "", "!isNull bridge_roverCtrl"];
    };
    bridge_fnc_roverHas = {
        private _need = _this;
        count _need == 0 || { (_need arrayIntersect ((items player) + (assignedItems player))) isNotEqualTo [] }
    };
    private _alone = bridge_cfg getOrDefault ["rover_standalone", "auto"];
    if (_alone isEqualTo "auto") then { _alone = !bridge_roverCtab; };
    if ((bridge_cfg getOrDefault ["rover", true]) && { _alone }) then {
        [] spawn {
            waitUntil { sleep 0.5; !isNull player };
            [player] call bridge_fnc_roverActions;
            player addEventHandler ["Respawn", { call bridge_fnc_roverClose; [_this select 0] call bridge_fnc_roverActions; }];
            player addEventHandler ["Killed", { call bridge_fnc_roverClose; }];
        };
    };
};
