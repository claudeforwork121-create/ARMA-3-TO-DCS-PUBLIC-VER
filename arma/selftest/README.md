# Self-test

`selftest.sqf` checks everything the project needs and gives one PASS / WARN / FAIL list. Nothing is changed or spawned.

**Run it:** with `@long_haul`, it runs by itself (Addon Options → Operation Long Haul → *Run in any mission*), or press **Ctrl+Shift+F9**. In an Eden mission, run `[] execVM "selftest\selftest.sqf";` from the debug console.

**It checks:**
- the bridge extension loads and has the AI CAS commands
- the required mods are loaded (CfgPatches names checked against each mod's source)
- every class the scripts use exists, and whether it needs a DLC you don't own
- every script compiles
- the config files are readable

**Output:** `[SELFTEST]` lines in the RPT, a hint on screen, and the full report on the clipboard.
