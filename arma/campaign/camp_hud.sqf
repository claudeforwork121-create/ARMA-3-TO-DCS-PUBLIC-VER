/*
    Minimal HUD (Bodycam style) and dark nights.  (design notes, 19 Dec 2026)  Client only.

    HUD (CBA setting "Minimal HUD", on by default):
      - Arma's weapon/ammo panel, group bar, squad radar, crosshair cursors, GPS panels and kill feed are hidden.
      - Ammo: no counter. Look at your rifle with ACE's "Check ammo" (Ctrl+R by default) for an estimate
        ("full", "almost empty"...), the way you'd feel the weight of a magazine.
      - Map and compass: only while you hold them (M with a map item; hold K with a compass), as Arma does
        when the server difficulty has map content and the compass HUD off.
      - Server side: set the difficulty preset's "Map content", "Waypoints", "Tactical ping" and
        "Third-person view" off (docs/setup/server-difficulty.md); a mod can't change those.

    Night (CBA setting "Dark nights", on by default): after dusk the eye adapts less, so moonless nights are
    really dark without NVGs. Night vision and thermals are not touched. The civilian system already uses
    the dark: from inside a house nobody sees you at night unless you're lit or very close.
*/
if (!hasInterface) exitWith {};

camp_fnc_hudApply = {
    if !(missionNamespace getVariable ["LH_setting_minimalHud", true]) exitWith { showHUD [true, true, true, true, true, true, true, true, true, true, true] };
    // [hud, info, radar, compass, direction, menu, group, cursors, panels, kills, showIcon3D]
    showHUD [true, false, false, true, false, true, false, false, false, false, false];
};

camp_fnc_nightLoop = {
    private _dark = false;
    while { true } do {
        sleep 10;
        private _want = (missionNamespace getVariable ["LH_setting_darkNights", true]) && { sunOrMoon < 0.6 } && { currentVisionMode player == 0 };
        if (_want isNotEqualTo _dark) then {
            _dark = _want;
            // [min, standard, max, luminance]: a wider aperture floor keeps dark places dark (first-night check: tune by eye)
            if (_dark) then { setApertureNew [8, 12, 18, 0.9] } else { setApertureNew [-1] };
        };
    };
};

[] spawn {
    waitUntil { !isNull player && { !isNull findDisplay 46 } };
    call camp_fnc_hudApply;
    player addEventHandler ["Respawn", { call camp_fnc_hudApply }];
    // some dialogs and vehicles turn parts back on: re-apply now and then
    [] spawn { while { true } do { sleep 15; call camp_fnc_hudApply } };
    [] spawn camp_fnc_nightLoop;
};
