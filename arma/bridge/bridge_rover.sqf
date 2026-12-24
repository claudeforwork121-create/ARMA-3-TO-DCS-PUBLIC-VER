// bridge_rover.sqf: the ROVER screen. The DCS pilot's pod (A-10C) or TADS (AH-64D) picture, live,
// for the people on the ground (docs/design/rover.md). Loaded by bridge_init.sqf on every machine.
//
//   pilot's PC: rover/rover_feed.py grabs the pod MFD -> small JPEGs -> the bridge DLL (rover.json)
//   server:     the DLL passes each frame as base64 pieces ("rover" callback); bridge_fnc_roverPiece
//               puts them together and sends the frame only to the players who have the screen open
//   client:     a web-browser control (LH_RoverBrowser, type 106) shows rover.html; each frame goes in
//               with ExecJS
//
// VERIFY in game: CT_WEBBROWSER on the stable branch; LoadFile of the page from the mod and from a
// mission folder; how big a string remoteExecCall carries comfortably; ExecJS with ~15 kB of text.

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

// a player opens or closes the screen (remoteExecCall'd to the server by the client)
bridge_fnc_roverWatch = {
    params ["_owner", "_on"];
    if (_on) then { bridge_roverViewers pushBackUnique _owner; } else { bridge_roverViewers = bridge_roverViewers - [_owner]; };
    publicVariable "bridge_roverLast";
};

if (isServer) then {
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
        [clientOwner, true] remoteExecCall ["bridge_fnc_roverWatch", 2];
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
        [clientOwner, false] remoteExecCall ["bridge_fnc_roverWatch", 2];
    };

    bridge_fnc_roverShow = {
        params ["_seq", "_w", "_h", "_b64"];
        if (isNull bridge_roverCtrl) exitWith {};
        bridge_roverFrameAt = time;
        // base64 has no quotes or backslashes, so it goes straight into the JS string
        [bridge_roverCtrl, ["ExecJS", format ["show(%1,%2,%3,'%4')", _seq, _w, _h, _b64]]] call bridge_fnc_roverBrowser;
    };

    // scroll-wheel actions; rover_items (empty = anyone) limits it to players carrying one of those items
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
    if (bridge_cfg getOrDefault ["rover", true]) then {
        [] spawn {
            waitUntil { sleep 0.5; !isNull player };
            [player] call bridge_fnc_roverActions;
            player addEventHandler ["Respawn", { call bridge_fnc_roverClose; [_this select 0] call bridge_fnc_roverActions; }];
            player addEventHandler ["Killed", { call bridge_fnc_roverClose; }];
        };
    };
};
