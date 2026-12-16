/*
    Bivouac progression: the catalog. Edit this file to change what you can earn.

    You start with standard-issue kit (tier 0 in every category), unlimited in quantity.
    Each mission raises ONE category by one tier, gives one MQ-9 part, or gives one special item.

    "categories": [id, name, match, max tier, default tier, rules]
        match      what items belong to the category:
                   ["weapon", 1|2|4]      primary / handgun / launcher
                   ["slot", 101|201|301]  muzzle / optic / side rail
                   ["nvg"]                night vision
                   ["gear", 801|701|605]  uniform / vest / headgear
                   ["items", [keywords]]  any item whose class or display name contains a keyword
        rules      [tier, [keywords]], highest tier first. First match wins (so "M4A1 Block II"
                   is caught by the tier-3 rule before the tier-0 "m4a1" rule). Keywords match
                   lower-case against "display name + class name".
        default    tier for items no rule matches (other armies' kit, mod items nobody named).
    Items in no category (magazines, grenades, medical, maps, facewear, ordinary backpacks,
    bipods) are always available.

    "specials": items earned once from a specific objective, outside the tiers (aviator kit).
    "tables":   objective type -> rewards in order: "cat:<id>", a part id or a special id.
    Python check: tools/test_progression.py reads this file and tests the rules.
*/
createHashMapFromArray [
    ["categories", [
        ["primary", "Rifles and machine guns", ["weapon", 1], 4, 2, [
            [4, [".300", "300 blk", "300blk", "mcx", "rattler", "xm7", "ngsw", "xm250", "lvoa", "urg-i", "honey badger"]],
            [3, ["block ii", "blockii", "mk18", "mk 18", "hk416", "416", "scar", "mk 17", "mk17", "mk 16", "mk16", "m110", "sr-25", "sr25", "g28", "mk 46", "mk46", "mk 48", "mk48", "mk 12", "mk12", "sopmod"]],
            [2, ["m27", "iar", "m38", "sdmr", "m14 ebr", "mk 14", "m39 emr", "m240l"]],
            [0, ["m4a1", "m16a4", "m16a2", "m249", "m240b", "m240", "m320"]]
        ]],
        ["handgun", "Pistols", ["weapon", 2], 2, 1, [
            [2, ["glock", "g19", "g17", "mk25", "p226", "fn509"]],
            [0, ["m9", "m17", "m18", "92fs"]]
        ]],
        ["launcher", "Launchers", ["weapon", 4], 3, 2, [
            [3, ["fim-92", "stinger", "javelin", "fgm-148", "fgm148"]],
            [2, ["maaws", "carl gustaf", "m3e1", "smaw"]],
            [0, ["m136", "at4", "m72", "law"]]
        ]],
        ["optic", "Optics", ["slot", 201], 4, 2, [
            [4, ["pas-13", "thermal", "tws", "clip-on", "pvs-30", "flir"]],
            [3, ["razor", "vortex", "atacr", "nightforce", "mk 5", "mk5", "specter", "tango6", "pvs-27"]],
            [2, ["exps", "t-2", "t2 micro", "micro t", "lpvo", "mk 6", "mk6", "1-6", "1-8"]],
            [1, ["eotech", "552", "553", "holo", "elcan", "m145"]],
            [0, ["m68", "cco", "aimpoint", "comp m", "m150", "rco", "acog", "ta31"]]
        ]],
        ["muzzle", "Muzzle devices and suppressors", ["slot", 101], 4, 2, [
            [4, ["rc2", "socom556-rc", "omega", "rugged", "nomad", "300 blk", "300blk", ".300"]],
            [3, ["rotex", "osprey", "socom762", "socom 762", "qdss", "nt4", "hush", "sandman"]],
            [2, ["suppress", "silenc", "snds"]],
            [0, ["flash", "hider", "birdcage", "compensator", "brake"]]
        ]],
        ["rail", "Lasers and weapon lights", ["slot", 301], 4, 1, [
            [4, ["mawl", "ngal", "raptar"]],
            [3, ["peq-16", "peq16", "dbal", "la-5", "la5"]],
            [2, ["m600", "m300", "x300", "wmx", "surefire"]],
            [0, ["peq-15", "peq15", "peq-2", "peq2"]]
        ]],
        ["nvg", "Night vision", ["nvg"], 4, 1, [
            [4, ["gpnvg", "ivas", "panoramic", "quad"]],
            [3, ["pvs-31", "pvs31", "envg-b", "envgb", "bnvd"]],
            [2, ["pvs-15", "pvs15", "psq-20", "psq20", "envg"]],
            [1, ["pvs-14", "pvs14"]],
            [0, ["pvs-7", "pvs7"]]
        ]],
        ["uniform", "Uniforms", ["gear", 801], 2, 1, [
            [2, ["g3", "g4", "crye", "combat shirt", "aor"]],
            [0, ["ocp", "acu", "marpat", "ucp", "army combat", "scorpion", "frog", "mcu"]]
        ]],
        ["vest", "Body armor and carriers", ["gear", 701], 3, 1, [
            [3, ["jpc", "avs", "lv-mbav", "mbav", "cpc", "6094", "lbt", "crye"]],
            [2, ["mpc", "tmc", "fapc"]],
            [0, ["iotv", "mtv", "iba", "interceptor", "otv", "spcs"]]
        ]],
        ["helmet", "Helmets", ["gear", 605], 3, 1, [
            [3, ["fast", "ops-core", "opscore", "airframe", "caiman", "high cut", "highcut"]],
            [0, ["ihps", "ach", "ech", "lwh", "mich", "pasgt"]]
        ]],
        ["radio", "Radios", ["items", ["acre_prc"]], 3, 2, [
            [3, ["prc117", "prc-117"]],
            [2, ["prc148", "prc-148"]],
            [1, ["prc152", "prc-152"]],
            [0, ["prc343", "prc-343"]]
        ]],
        ["electronics", "JTAC electronics", ["items", ["ace_vector", "ace_microdagr", "ace_dagr", "ace_ir_strobe", "uavterminal", "ace_huntir", "rangefinder", "laserdesignator", "ace_mx2a", "ace_yardage450"]], 2, 1, [
            [2, ["uavterminal", "huntir", "mx2a"]],
            [1, ["vector", "microdagr", "dagr", "strobe"]],
            [0, ["rangefinder", "laserdesignator", "yardage"]]
        ]]
    ]],
    // shown in the status screen next to the night vision tier
    ["tube_quality", ["Gen 2 (PVS-7)", "Gen 3 (PVS-14)", "Gen 3+ binocular", "Filmless white phosphor", "Panoramic / IVAS"]],
    ["specials", createHashMapFromArray [
        ["avi_pvs5",   ["AN/PVS-5 (aviator NODs)", [["nvg", ["pvs-5", "pvs5"]]]]],
        ["avi_suit",   ["Flight suits",            [["gear", 801, ["flight", "coverall", "cwu", "pilot"]]]]],
        ["avi_helmet", ["Flight helmets",          [["gear", 605, ["hgu", "flight helmet", "pilot helmet", "sph-4", "zsh"]], ["class", ["H_PilotHelmetHeli_B", "H_PilotHelmetFighter_B"]]]]]
    ]],
    ["parts", createHashMapFromArray [
        ["mq9_airframe", ["MQ-9 airframe",           "mq9"]],
        ["mq9_engine",   ["MQ-9 engine (turboprop)", "mq9"]],
        ["mq9_flir",     ["MTS-B FLIR turret",       "mq9"]],
        ["mq9_satcom",   ["SATCOM datalink",         "mq9"]],
        ["mq9_gcs",      ["Ground control station",  "mq9"]]
    ]],
    ["assets", createHashMapFromArray [
        ["mq9", ["MQ-9 Reaper (ISR, FLIR)", ["mq9_airframe", "mq9_engine", "mq9_flir", "mq9_satcom", "mq9_gcs"], "isr"]]
    ]],
    ["tables", createHashMapFromArray [
        ["airbase",     ["mq9_airframe", "avi_pvs5", "mq9_engine", "avi_suit", "avi_helmet", "mq9_flir", "cat:nvg"]],
        ["comms_site",  ["mq9_satcom", "cat:radio", "cat:electronics"]],
        ["air_defense", ["mq9_flir", "cat:launcher", "cat:optic"]],
        ["compound",    ["mq9_gcs", "cat:helmet", "cat:vest", "cat:uniform"]],
        ["depot",       ["mq9_engine", "cat:primary", "cat:muzzle", "cat:handgun"]],
        ["convoy",      ["mq9_engine", "cat:launcher", "cat:vest"]],
        ["cas",         ["cat:electronics", "cat:radio", "cat:optic"]],
        ["cqb",         ["cat:rail", "cat:muzzle", "cat:primary", "cat:handgun"]],
        ["night",       ["cat:nvg", "cat:rail"]]
    ]],
    ["fallback", ["cat:primary", "cat:optic", "cat:rail", "cat:muzzle", "cat:nvg", "cat:vest", "cat:helmet", "cat:uniform", "cat:handgun", "cat:launcher", "cat:radio", "cat:electronics"]],
    // ISR call-in: UAV classes tried in order; "kw:" = first UAV whose name contains the keyword
    ["isr_uav", ["kw:mq-9", "kw:mq9", "kw:reaper", "B_UAV_02_dynamicLoadout_F"]],
    ["isr_minutes", 20],
    ["isr_alt", 4500],
    ["isr_radius", 3000],
    ["isr_per_mission", 1]
]
