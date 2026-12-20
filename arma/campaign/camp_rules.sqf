/*
    Long Haul campaign rules: difficulty, saves, safe houses, persistent wounds.  (design notes, 19 Dec 2026)

    Difficulty (CBA setting "Difficulty", locked into the campaign the first time it starts):
      0 Easy      respawns; on death you lose only half the FOB kit you carried.
      1 Middle    one life per op: dying on an op fails it, the kit you carried is lost, and the enemy gets
                  stronger around where you died. The campaign goes on.
      2 Iron Man  one life: the first death ends the campaign. Harder wounds (lower damage threshold,
                  faster bleeding, more pain, wounds reopen more), half again as many enemies.

    Saves: only at the FOB or a safe house, and only with no enemy within 800 m that knows about you.
      Antistasi's timed autosave is switched off. Easy starts with 8 saves, Middle with 4, and each
      finished main operation gives one back. Iron Man has no cap but can never rewind: a death is
      saved at once and ends the campaign. Saves made through Antistasi's own menu are counted too.

    Wounds: your ACE medical state is stored when the game saves and at the end of each op, and put back
      when you join. "Rest at the FOB" heals you, but skips a mission: half a day passes, the board's jobs
      expire and every main operation still waiting digs in a little more.

    Server owns the rules; clients get the actions. Needs camp_init.sqf (camp_state, camp_fnc_save).
*/

camp_rulesCfg = createHashMapFromArray [
    // mode -> [name, player damage threshold, bleeding, pain, wound reopen, enemy multiplier, saves at start, kit lost on death]
    [0, ["Easy",     3.0, 0.75, 0.8, 0.5, 1.0, 8, 0.5]],
    [1, ["Middle",   2.0, 1.0,  1.0, 0.6, 1.2, 4, 1.0]],
    [2, ["Iron Man", 1.2, 1.3,  1.2, 0.8, 1.5, -1, 1.0]]
];

camp_fnc_mode = { camp_state getOrDefault ["mode", 1] };
camp_fnc_modeRow = { camp_rulesCfg get (call camp_fnc_mode) };
camp_fnc_modeName = { (call camp_fnc_modeRow) select 0 };

// ------------------------------------------------------------ difficulty (server)
camp_fnc_rulesInit = {
    if (!isServer) exitWith {};
    if !("mode" in camp_state) then {
        private _m = missionNamespace getVariable ["LH_setting_difficulty", 1];
        camp_state set ["mode", _m];
        camp_state set ["saves_left", ((camp_rulesCfg get _m) select 6)];
        camp_state set ["over", false];
        camp_state set ["wounds", createHashMap];
        camp_state set ["hot", []];          // [[pos, level], ...] where the enemy got stronger
        camp_state set ["safehouses", []];
        (camp_state get "fob_items") pushBackUnique "LH_TacMirror";   // starter door kit
        call camp_fnc_save;
    };
    (call camp_fnc_modeRow) params ["_name", "_thr", "_bleed", "_pain", "_reopen"];
    if (!isNil "CBA_settings_fnc_set") then {
        {
            _x params ["_k", "_v"];
            [_k, _v, 2, "server"] call CBA_settings_fnc_set;
        } forEach [["ace_medical_playerDamageThreshold", _thr], ["ace_medical_bleedingCoefficient", _bleed],
                   ["ace_medical_painCoefficient", _pain], ["ace_medical_treatment_woundReopenChance", _reopen]];
    };
    // Antistasi's timed autosave would save mid-fight: off. Saves go through the FOB / safe house action.
    if (!isNil "autoSaveInterval") then { autoSaveInterval = 1e9; autoSaveTime = 1e9 };
    // count every save, ours or Antistasi's menu, and store wounds with it (CBA event, Antistasi Ultimate source)
    if (!isNil "CBA_fnc_addEventHandler") then {
        ["A3A_event_serverGameSave", { call camp_fnc_onGameSave }] call CBA_fnc_addEventHandler;
    };
    addMissionEventHandler ["EntityKilled", {
        params ["_u"];
        if (isPlayer _u) then { [_u] call camp_fnc_playerDied };
    }];
    ["RULES", [["mode", _name], ["saves_left", camp_state get "saves_left"], ["over", camp_state get "over"]]] call camp_fnc_log;
};

// enemy count multiplier at a position: difficulty x how hot that area is (Middle-mode deaths)
camp_fnc_enemyMult = {
    params [["_pos", []]];
    private _m = (call camp_fnc_modeRow) select 5;
    if (_pos isNotEqualTo []) then {
        {
            _x params ["_p", "_lvl"];
            if (_p distance2D _pos < 3000) then { _m = _m * (1 + 0.25 * _lvl) };
        } forEach (camp_state getOrDefault ["hot", []]);
    };
    _m min 3
};

camp_fnc_playerDied = {
    params ["_u"];
    private _mode = call camp_fnc_mode;
    private _pos = getPosATL _u;
    ["PLAYER_DIED", [["name", name _u], ["mode", call camp_fnc_modeName], ["op", camp_activeOp]]] call camp_fnc_log;
    switch (_mode) do {
        case 2: {
            if (camp_state getOrDefault ["over", false]) exitWith {};
            camp_state set ["over", true];
            camp_state set ["over_info", [name _u, camp_activeOp, (camp_state get "ops") joinString ","]];
            call camp_fnc_save;
            // save at once so quitting can't undo it
            if (!isNil "A3A_fnc_saveLoop") then { camp_ruleSave = true; [] spawn A3A_fnc_saveLoop };
            if (camp_activeOp != "") then { call camp_fnc_abortOp };
            format ["<t size='1.4' color='#ff6060'>IRON MAN</t><br/>%1 is dead.<br/>The campaign is over.", name _u] remoteExec ["camp_fnc_hintLocal", 0];
        };
        case 1: {
            if (camp_activeOp == "") exitWith {};
            private _hot = camp_state getOrDefault ["hot", []];
            private _i = _hot findIf { (_x select 0) distance2D _pos < 1500 };
            if (_i >= 0) then { (_hot select _i) set [1, ((_hot select _i) select 1) + 1] } else { _hot pushBack [_pos, 1] };
            camp_state set ["hot", _hot];
            call camp_fnc_save;
            format ["%1 died. The operation has failed and the enemy is reinforcing that area.", name _u] remoteExec ["hint", 0];
            call camp_fnc_abortOp;
        };
        default {};
    };
};

// ------------------------------------------------------------ saves
camp_fnc_savePoints = {
    // FOB plus any safe houses
    private _p = [];
    private _fob = call camp_fnc_fob;
    if (_fob isNotEqualTo []) then { _p pushBack _fob };
    _p + (camp_state getOrDefault ["safehouses", []])
};

camp_fnc_canSave = {
    // [ok, reason] for this player
    params ["_unit"];
    if (camp_state getOrDefault ["over", false]) exitWith { [false, "The campaign is over."] };
    if ((call camp_fnc_savePoints) findIf { _unit distance2D _x < 60 } < 0) exitWith { [false, "Saves only at the FOB or a safe house."] };
    private _foe = call camp_fnc_enemySide;
    private _close = allUnits select { side group _x == _foe && { alive _x } && { _x distance2D _unit < 800 } && { (_x knowsAbout _unit) > 1.5 } };
    if (_close isNotEqualTo []) exitWith { [false, "Not with the enemy this close. Break contact first."] };
    if (camp_activeOp != "" && { (camp_opState getOrDefault ["spawned", false]) }) exitWith { [false, "Not in the middle of an operation."] };
    private _left = camp_state getOrDefault ["saves_left", -1];
    if (_left == 0) exitWith { [false, "No saves left. Finish a main operation to earn one."] };
    [true, ""]
};

camp_fnc_requestSave = {
    // server; remoteExec from the save action
    params ["_unit"];
    ([_unit] call camp_fnc_canSave) params ["_ok", "_why"];
    if (!_ok) exitWith { _why remoteExec ["hint", remoteExecutedOwner] };
    camp_ruleSave = true;
    if (!isNil "A3A_fnc_saveLoop") then { [] spawn A3A_fnc_saveLoop } else { call camp_fnc_onGameSave };
};

camp_fnc_onGameSave = {
    // runs on every save (Antistasi's event): count it, store wounds
    private _ours = !isNil "camp_ruleSave" && { camp_ruleSave };
    camp_ruleSave = false;
    private _left = camp_state getOrDefault ["saves_left", -1];
    if (_left > 0) then { camp_state set ["saves_left", _left - 1] };
    { [_x] call camp_fnc_storeWounds } forEach allPlayers;
    call camp_fnc_save;
    private _msg = if (_left < 0) then { "Saved." } else { format ["Saved. Saves left: %1.", (_left - 1) max 0] };
    if (!_ours) then { _msg = _msg + " (Saved from the Antistasi menu: it counts, and the campaign rules say FOB or safe house only.)" };
    _msg remoteExec ["hint", 0];
    ["SAVE", [["ours", _ours], ["left", camp_state get "saves_left"]]] call camp_fnc_log;
};

camp_fnc_kitLossShare = { (call camp_fnc_modeRow) select 7 };

camp_fnc_earnSave = {
    // a finished main operation gives a save back (not on Iron Man: no cap)
    private _left = camp_state getOrDefault ["saves_left", -1];
    if (_left >= 0) then { camp_state set ["saves_left", _left + 1]; call camp_fnc_save };
};

// ------------------------------------------------------------ safe houses
camp_fnc_addSafehouse = {
    // server; from the action. Inside a building, 2 km+ from the FOB and other safe houses, no enemies within 500 m
    params ["_unit"];
    private _pos = getPosATL _unit;
    private _sh = camp_state getOrDefault ["safehouses", []];
    private _why = switch (true) do {
        case (count _sh >= 3): { "Three safe houses is the limit." };
        case ((nearestObjects [_unit, ["House"], 12]) isEqualTo [] || { !(lineIntersects [eyePos _unit, eyePos _unit vectorAdd [0, 0, 15], _unit]) }): { "A safe house has to be inside a building." };
        case (((call camp_fnc_savePoints) findIf { _x distance2D _pos < 2000 }) >= 0): { "Too close to the FOB or another safe house (2 km)." };
        case ((allUnits findIf { side group _x == (call camp_fnc_enemySide) && { _x distance2D _pos < 500 } }) >= 0): { "Not with the enemy this close." };
        default { "" };
    };
    if (_why != "") exitWith { _why remoteExec ["hint", remoteExecutedOwner] };
    _sh pushBack _pos;
    camp_state set ["safehouses", _sh];
    call camp_fnc_save;
    private _m = createMarker [format ["camp_safehouse_%1", count _sh], _pos];
    _m setMarkerTypeLocal "loc_Bunker"; _m setMarkerText format ["Safe house %1", count _sh];
    format ["Safe house %1 set up. You can save and rest here.", count _sh] remoteExec ["hint", remoteExecutedOwner];
};

// ------------------------------------------------------------ persistent wounds
camp_fnc_storeWounds = {
    // server: keeps the player's ACE medical state with the campaign (needs ACE's public serialize function)
    params ["_unit"];
    if (isNil "ace_medical_fnc_serializeState" || { !alive _unit }) exitWith {};
    (camp_state get "wounds") set [getPlayerUID _unit, [_unit] call ace_medical_fnc_serializeState];
};

camp_fnc_restoreWounds = {
    // client, on join: puts last session's wounds back on you
    if (isNil "ace_medical_fnc_deserializeState") exitWith {};
    private _w = (camp_state getOrDefault ["wounds", createHashMap]) getOrDefault [getPlayerUID player, ""];
    if (_w isEqualTo "") exitWith {};
    [player, _w] call ace_medical_fnc_deserializeState;
    if (!isNil "ace_medical_fnc_isInjured" && { [player] call ace_medical_fnc_isInjured }) then {
        hint "You're still carrying last mission's wounds. Treat them, or rest at the FOB (skips a mission).";
    };
};

camp_fnc_rest = {
    // server; from the action at the FOB or a safe house: heal, but skip a mission
    params ["_unit"];
    if (camp_activeOp != "") exitWith { "Not during an operation." remoteExec ["hint", remoteExecutedOwner] };
    if ((call camp_fnc_savePoints) findIf { _unit distance2D _x < 60 } < 0) exitWith { "Rest at the FOB or a safe house." remoteExec ["hint", remoteExecutedOwner] };
    { if (_x distance2D _unit < 60 && { !isNil "ace_medical_fnc_fullHeal" }) then { [_x] remoteExec ["ace_medical_fnc_fullHeal", _x] } } forEach allPlayers;
    { (camp_state get "wounds") deleteAt (getPlayerUID _x) } forEach (allPlayers select { _x distance2D _unit < 60 });
    skipTime 12;
    camp_state set ["rested", (camp_state getOrDefault ["rested", 0]) + 1];
    if (!isNil "camp_fnc_boardAdvance") then { [0.5] call camp_fnc_boardAdvance };   // jobs expire, main ops dig in
    call camp_fnc_save;
    "You rest. Half a day passes. The enemy hasn't been resting." remoteExec ["hint", 0];
    ["REST", [["by", name _unit]]] call camp_fnc_log;
};

// ------------------------------------------------------------ client actions (FOB box and anywhere for the safe house)
camp_fnc_rulesClient = {
    waitUntil { !isNil "camp_state" && { "mode" in camp_state } };
    call camp_fnc_restoreWounds;
    if (camp_state getOrDefault ["over", false]) then {
        (camp_state getOrDefault ["over_info", ["", "", ""]]) params ["_who", "_op"];
        hint parseText format ["<t size='1.3' color='#ff6060'>IRON MAN: campaign over</t><br/>%1 died%2.<br/>Start a new Antistasi game to begin again.", _who, ["", " on " + _op] select (_op != "")];
    };
    player addAction ["<t color='#9fd3ff'>Save the game</t>", { [player] remoteExec ["camp_fnc_requestSave", 2] }, nil, 1, false, true, "",
        "isNull objectParent player && { (call camp_fnc_savePoints) findIf { player distance2D _x < 60 } >= 0 }"];
    player addAction ["<t color='#9fd3ff'>Rest (heal, skips a mission)</t>", { [player] remoteExec ["camp_fnc_rest", 2] }, nil, 0.9, false, true, "",
        "isNull objectParent player && { camp_activeOp == '' } && { (call camp_fnc_savePoints) findIf { player distance2D _x < 60 } >= 0 }"];
    player addAction ["<t color='#9fd3ff'>Set up a safe house here</t>", { [player] remoteExec ["camp_fnc_addSafehouse", 2] }, nil, 0.5, false, true, "",
        "isNull objectParent player && { count (camp_state getOrDefault ['safehouses', []]) < 3 } && { (nearestObjects [player, ['House'], 12]) isNotEqualTo [] }"];
};

if (isServer) then { call camp_fnc_rulesInit };
if (hasInterface) then { [] spawn camp_fnc_rulesClient };
