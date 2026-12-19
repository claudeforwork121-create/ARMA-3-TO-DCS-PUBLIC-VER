/*
    Enemy soldiers you can't learn one pattern for.  (design notes, 19 Dec 2026)  LAMBS Danger stays the base.

    Every enemy soldier gets a personality rolled when he spawns:
      veteran    (20%)  better eyes and aim, patient: when he knows where you are but can't see you he
                        holds and waits for you to show yourself; watches for your reload
      regular    (35%)  as LAMBS plays him
      green      (25%)  poor aim, low nerve: when suppressed he hugs the ground and sprays back blind
      surrender  (10%)  wounded and alone, he gives up (ACE surrender) instead of fighting to the death
      runner     (10%)  hurt or outmatched, he breaks and runs
    Squad leaders are never green or runners.

    The reload window: when you empty a magazine (and longer when a machine gun runs dry), veterans and
    some regulars within 200 m who know where you are take the moment: they come up and fire, and a
    veteran pushes a few metres closer.

    At night some soldiers in buildings are asleep (camp_asleep), and anyone who hears a stack-up at the
    door is alert for a minute (camp_alertUntil). The door gear (camp_doorgear.sqf) uses both.
*/

camp_aiCfg = createHashMapFromArray [
    ["roll", [["veteran", 20], ["regular", 35], ["green", 25], ["surrender", 10], ["runner", 10]]],
    ["window_r", 200],
    ["sleep_share", 0.4]
];

camp_fnc_rollPersona = {
    params ["_u"];
    private _roll = camp_aiCfg get "roll";
    if (leader group _u == _u) then { _roll = _roll select { !((_x select 0) in ["green", "runner"]) } };
    private _tot = 0; { _tot = _tot + (_x select 1) } forEach _roll;
    private _r = random _tot;
    private _p = "regular";
    { _r = _r - (_x select 1); if (_r <= 0) exitWith { _p = _x select 0 } } forEach _roll;
    _p
};

camp_fnc_applyPersona = {
    params ["_u"];
    if (!local _u || { isPlayer _u } || { !(_u isKindOf "CAManBase") }) exitWith {};
    if (side group _u != (call camp_fnc_enemySide)) exitWith {};
    if ((_u getVariable ["camp_persona", ""]) != "") exitWith {};
    private _p = [_u] call camp_fnc_rollPersona;
    _u setVariable ["camp_persona", _p, true];
    switch (_p) do {
        case "veteran": {
            _u setSkill ["spotDistance", 0.85]; _u setSkill ["spotTime", 0.8]; _u setSkill ["aimingAccuracy", 0.55];
            _u setSkill ["courage", 1]; _u allowFleeing 0;
            [_u] spawn camp_fnc_patience;
        };
        case "green": {
            _u setSkill ["aimingAccuracy", 0.12]; _u setSkill ["aimingShake", 0.15]; _u setSkill ["courage", 0.25]; _u setSkill ["spotTime", 0.3];
            _u addEventHandler ["Suppressed", {
                params ["_u", "_dist", "_shooter"];
                if (time < (_u getVariable ["camp_sprayT", -99]) + 6) exitWith {};
                _u setVariable ["camp_sprayT", time];
                _u setUnitPos "DOWN";
                if (!isNull _shooter) then { _u doSuppressiveFire ((getPosASL _shooter) vectorAdd [random 20 - 10, random 20 - 10, random 4]) };
            }];
        };
        case "surrender": {
            _u addEventHandler ["Hit", {
                params ["_u"];
                if (!alive _u || { _u getVariable ["camp_gaveUp", false] }) exitWith {};
                private _friends = (units group _u) select { alive _x && { _x != _u } && { _x distance _u < 40 } };
                if (_friends isEqualTo [] || { damage _u > 0.3 && { random 1 < 0.5 } }) then {
                    _u setVariable ["camp_gaveUp", true, true];
                    if (!isNil "ace_captives_fnc_setSurrendered") then { [_u, true] call ace_captives_fnc_setSurrendered } else { _u action ["Surrender", _u] };
                    ["SURRENDER", [["grid", mapGridPosition _u]]] call camp_fnc_log;
                };
            }];
        };
        case "runner": {
            _u allowFleeing 0.9;
            _u addEventHandler ["Hit", {
                params ["_u", "_src"];
                if (!alive _u || { _u getVariable ["camp_ran", false] }) exitWith {};
                _u setVariable ["camp_ran", true];
                [_u] joinSilent createGroup [side group _u, true];
                private _away = if (isNull _src) then { _u getPos [300, random 360] } else { _u getPos [300, _src getDir _u] };
                _u setUnitPos "UP"; _u forceSpeed 20; _u doMove _away;
            }];
        };
        default {};
    };
    // some garrison soldiers in buildings are asleep at night
    if ((dayTime < 5 || { dayTime > 23 }) && { !isNull (nearestBuilding _u) } && { (_u distance (nearestBuilding _u)) < 8 } && { random 1 < (camp_aiCfg get "sleep_share") }) then {
        _u setVariable ["camp_asleep", true, true];
    };
};

camp_fnc_patience = {
    // veteran: knows you're there, can't see you -> holds and waits instead of walking into your sights
    params ["_u"];
    while { alive _u } do {
        sleep 4;
        if (behaviour _u != "COMBAT") then { continue };
        private _t = _u findNearestEnemy _u;
        if (isNull _t) then { continue };
        private _sees = ([_u, "VIEW", _t] checkVisibility [eyePos _u, aimPos _t]) > 0.4;
        if (!_sees && { (_u knowsAbout _t) > 2 } && { _u distance _t < 300 }) then {
            if !(_u getVariable ["camp_holding", false]) then {
                _u setVariable ["camp_holding", true];
                doStop _u; _u doWatch _t; _u setUnitPos "MIDDLE";
            };
        } else {
            if (_u getVariable ["camp_holding", false]) then { _u setVariable ["camp_holding", false]; _u doFollow (leader group _u); _u setUnitPos "AUTO" };
        };
    };
};

camp_fnc_reloadWindow = {
    // server: a player just ran dry. _mg: a machine gun (longer window)
    params ["_p", "_mg"];
    private _foe = call camp_fnc_enemySide;
    {
        private _u = _x;
        private _per = _u getVariable ["camp_persona", "regular"];
        private _chance = switch (_per) do { case "veteran": { [0.7, 0.9] select _mg }; case "regular": { [0.25, 0.45] select _mg }; default { 0 } };
        if (random 1 > _chance) then { continue };
        [_u, _p, _mg, _per] spawn {
            params ["_u", "_p", "_mg", "_per"];
            sleep (0.3 + random 0.6);
            _u setUnitPos "UP";
            _u doWatch _p; _u doTarget _p;
            if (_per == "veteran") then { _u doMove ((getPosATL _u) getPos [8 + random 7, _u getDir _p]) };
            sleep 0.8;
            _u doFire _p;
            sleep ([3, 6] select _mg);
            _u setUnitPos "AUTO"; _u doFollow (leader group _u);
        };
    } forEach (allUnits select { side group _x == _foe && { alive _x } && { local _x } && { _x distance _p < (camp_aiCfg get "window_r") } && { (_x knowsAbout _p) > 1.5 } });
    ["RELOAD_WINDOW", [["mg", _mg]]] call camp_fnc_log;
};

// ------------------------------------------------------------ hooks
camp_fnc_aiClient = {
    waitUntil { !isNull player };
    player addEventHandler ["FiredMan", {
        params ["_unit", "_weapon", "_muzzle"];
        if (_weapon in ["Put", "Throw"]) exitWith {};
        if ((_unit ammo _muzzle) > 0) exitWith {};
        private _mg = ((_weapon call BIS_fnc_itemType) select 1) == "MachineGun";
        [_unit, _mg] remoteExec ["camp_fnc_reloadWindow", 0];   // every machine that owns AI (server, headless clients)
    }];
};

// every enemy soldier, also the ones Antistasi spawns, gets a personality where he's local
if (!isNil "CBA_fnc_addClassEventHandler") then {
    ["CAManBase", "init", { params ["_u"]; [_u] spawn { params ["_u"]; sleep 1; [_u] call camp_fnc_applyPersona } }, true, [], true] call CBA_fnc_addClassEventHandler;
    ["CAManBase", "local", { params ["_u", "_local"]; if (_local) then { [_u] call camp_fnc_applyPersona } }] call CBA_fnc_addClassEventHandler;
};
if (hasInterface) then { [] spawn camp_fnc_aiClient };
