/*
    ai_cas_view.sqf  -  see what the pilot's pod (or the drone) sees, on your own screen.

    Every machine with a screen, from init.sqf:
        [] execVM "ai_cas\ai_cas_view.sqf";

    Ctrl+T cycles:  off -> jet pod -> drone camera -> off   (CBA keybind "Long Haul: pod view",
    rebindable in Options > Controls > Addon Options; without CBA it's an action menu entry).
    Ctrl+Shift+T makes the picture bigger / smaller.

    The picture is a render-to-texture camera that rides the jet (or drone) and looks at the
    crosshairs the server publishes (aicas_sensor / isr_point). The overlay shows the mode
    (WHOT / BHOT / TV), the crosshairs' grid, and range and bearing from you, so you can talk
    the pilot on by what you both see: "from your crosshairs, north 300".
    UNTESTED IN GAME: if the picture is black, check the setPiPEffect numbers and that
    Options > Video > PiP is on.
*/
if (!hasInterface) exitWith {};

aicas_view_src = 0;      // 0 off, 1 jet, 2 drone
aicas_view_big = false;
aicas_view_cam = objNull;
aicas_view_ctrls = [];

aicas_fnc_viewClose = {
    if (!isNull aicas_view_cam) then {
        aicas_view_cam cameraEffect ["Terminate", "Back", "aicas_pod"];
        camDestroy aicas_view_cam;
        aicas_view_cam = objNull;
    };
    { ctrlDelete _x } forEach aicas_view_ctrls;
    aicas_view_ctrls = [];
    if (!isNil "aicas_view_sym" && { !isNil "aicas_fnc_symDelete" }) then { [aicas_view_sym] call aicas_fnc_symDelete; aicas_view_sym = nil };
    if (!isNil "aicas_view_eh") then { removeMissionEventHandler ["EachFrame", aicas_view_eh]; aicas_view_eh = nil };
};

aicas_fnc_viewOpen = {
    call aicas_fnc_viewClose;
    private _d = findDisplay 46;
    if (isNull _d) exitWith {};
    private _pw = if (aicas_view_big) then { 0.62 * safeZoneW } else { 0.34 * safeZoneW };
    private _ph = _pw * 0.75 * (getResolution select 4);   // keep it 4:3 on any aspect ratio
    private _px = safeZoneX + safeZoneW - _pw - 0.01 * safeZoneW;
    private _py = safeZoneY + 0.06 * safeZoneH;

    private _bg = _d ctrlCreate ["RscText", -1];
    _bg ctrlSetPosition [_px - 0.004, _py - 0.004, _pw + 0.008, _ph + 0.06 * safeZoneH];
    _bg ctrlSetBackgroundColor [0, 0, 0, 0.75];
    _bg ctrlCommit 0;

    private _pic = _d ctrlCreate ["RscPicture", -1];
    _pic ctrlSetPosition [_px, _py, _pw, _ph];
    _pic ctrlSetText "#(argb,512,512,1)r2t(aicas_pod,1.0)";
    _pic ctrlCommit 0;

    // targeting-pod symbology (ai_cas_rover.sqf), same as on cTab
    aicas_view_sym = if (isNil "aicas_fnc_symCreate") then { createHashMap } else { [_d, [_px, _py, _pw, _ph]] call aicas_fnc_symCreate };

    private _txt = _d ctrlCreate ["RscStructuredText", -1];
    _txt ctrlSetPosition [_px, _py + _ph, _pw, 0.055 * safeZoneH];
    _txt ctrlCommit 0;

    aicas_view_ctrls = [_bg, _pic, _txt];
    aicas_view_txt = _txt;

    aicas_view_cam = "camera" camCreate [0, 0, 1000];
    aicas_view_cam cameraEffect ["Internal", "Back", "aicas_pod"];
    aicas_view_mode = -1;

    aicas_view_eh = addMissionEventHandler ["EachFrame", {
        private _src = objNull; private _pt = [];
        if (aicas_view_src == 1) then {
            if (!isNil "aicas_plane") then { _src = aicas_plane };
            if (!isNil "aicas_sensor") then { _pt = aicas_sensor };
        } else {
            if (!isNil "isr_uav") then { _src = isr_uav };
            if (!isNil "isr_point") then { _pt = isr_point };
        };
        if (isNull _src || { !alive _src } || { _pt isEqualTo [] } || { _pt isEqualTo [0, 0, 0] }) exitWith {
            aicas_view_txt ctrlSetStructuredText parseText format ["<t size='0.9' color='#ffcc66'>%1: no picture (not on station)</t>", ["", "PILOT POD", "DRONE"] select aicas_view_src];
        };
        private _from = (getPosASL _src) vectorAdd [0, 0, -2.5];
        aicas_view_cam setPosASL _from;
        aicas_view_cam camSetTarget (ASLToAGL _pt);
        aicas_view_cam camSetFov (if (aicas_view_src == 1 && { !isNil "aicas_fov" }) then { aicas_fov } else { 0.12 });
        aicas_view_cam camCommit 0;
        private _mode = if (!isNil "aicas_pipMode" && { aicas_view_src == 1 }) then { aicas_pipMode } else { 2 };
        if (_mode != aicas_view_mode) then { "aicas_pod" setPiPEffect [_mode]; aicas_view_mode = _mode };
        if (!isNil "aicas_fnc_symUpdate" && { count aicas_view_sym > 0 }) then {
            [aicas_view_sym, aicas_view_src, _from, _pt, (if (aicas_view_src == 1 && { !isNil "aicas_fov" }) then { aicas_fov } else { 0.12 }), _mode, _src] call aicas_fnc_symUpdate;
        };
        private _me = getPosASL player;
        aicas_view_txt ctrlSetStructuredText parseText format [
            "<t size='0.85' font='EtelkaMonospacePro'>%1  %2  crosshairs %3  |  from you %4 m, %5&#176;  |  slant %6 km</t>",
            ["", "POD", "DRONE"] select aicas_view_src,
            ["TV", "", "WHOT", "", "", "", "", "BHOT"] param [_mode, "IR"],
            mapGridPosition (ASLToAGL _pt),
            round (_me distance2D _pt), round (_me getDir _pt),
            ((_from vectorDistance _pt) / 1000) toFixed 1
        ];
    }];
};

aicas_fnc_viewCycle = {
    aicas_view_src = (aicas_view_src + 1) % 3;
    if (aicas_view_src == 0) then { call aicas_fnc_viewClose } else { call aicas_fnc_viewOpen };
    systemChat (["Pod view off", "Pod view: pilot", "Pod view: drone"] select aicas_view_src);
};

aicas_fnc_viewSize = {
    aicas_view_big = !aicas_view_big;
    if (aicas_view_src > 0) then { call aicas_fnc_viewOpen };
};

[] spawn {
    waitUntil { !isNull (findDisplay 46) && { !isNull player } };
    if (!isNil "CBA_fnc_addKeybind") then {
        // 20 = T.  [shift, ctrl, alt]
        ["Long Haul", "aicas_view", "Pod view (off / pilot / drone)", { call aicas_fnc_viewCycle; true }, "", [20, [false, true, false]]] call CBA_fnc_addKeybind;
        ["Long Haul", "aicas_view_size", "Pod view size", { call aicas_fnc_viewSize; true }, "", [20, [true, true, false]]] call CBA_fnc_addKeybind;
    } else {
        player addAction ["<t color='#7fd3ff'>Pod view (off / pilot / drone)</t>", { call aicas_fnc_viewCycle }, nil, 0.4, false, true];
        player addEventHandler ["Respawn", { (_this select 0) addAction ["<t color='#7fd3ff'>Pod view (off / pilot / drone)</t>", { call aicas_fnc_viewCycle }, nil, 0.4, false, true] }];
    };
    systemChat "AI CAS: Ctrl+T shows the pilot's pod.";
};
