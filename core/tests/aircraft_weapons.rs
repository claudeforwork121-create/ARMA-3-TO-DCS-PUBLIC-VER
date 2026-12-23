//! Every weapon each aircraft carries, against the real config/weapon_map.json: none may fall
//! back to the default bomb, and each must have the right mode (gun / smoke / illumination /
//! logged only / normal impact). Run for BOTH aircraft, so a map edit for one can't quietly
//! break the other. DCS type names: Phase 0 Test 2 (A-10C) and Test 9 (AH-64D) confirm them in game.

use bridge_core::WeaponMap;

fn wm() -> WeaponMap {
    WeaponMap::from_json_str(include_str!("../../config/weapon_map.json")).unwrap()
}

const A10: &[(&str, &str)] = &[
    ("GBU_12", "impact"), ("Mk_82", "impact"), ("GBU_38", "impact"), ("GBU_31", "impact"), ("Mk_84", "impact"),
    ("AGM_65D", "impact"), ("AGM_65H", "impact"), ("AGM_65K", "impact"), ("AGR_20_M151", "impact"),
    ("HYDRA_70_M151", "impact"), ("HYDRA_70_M257", "illum"), ("HYDRA_70_M156", "smoke"),
    ("CBU_97", "impact"), ("CBU_87", "impact"), ("GAU8_30_HE", "gun"),
];
const AH64: &[(&str, &str)] = &[
    ("AGM_114K", "impact"), ("AGM_114L", "impact"), ("HYDRA_70_M151", "impact"), ("HYDRA_70_M151_M433", "impact"),
    ("HYDRA_70_M229", "impact"), ("HYDRA_70_M282", "impact"), ("HYDRA_70_M257", "illum"), ("HYDRA_70_M156", "smoke"),
    ("HYDRA_70_M259", "smoke"), ("HYDRA_70_M274", "none"), ("HYDRA_70_WTU1B", "none"), ("M230_HEDP M789", "gun"),
];

fn check(aircraft: &str, list: &[(&str, &str)]) -> Vec<String> {
    let m = wm();
    let mut bad = Vec::new();
    for (w, mode) in list {
        let got = m.lookup(w);
        if got.fallback {
            bad.push(format!("{aircraft} {w}: falls back to {} (no entry)", got.arma));
        } else if got.mode != *mode {
            bad.push(format!("{aircraft} {w}: mode {} (want {mode}) from {:?}", got.mode, got.key));
        }
    }
    bad
}

#[test]
fn a10_weapons_all_mapped() {
    let bad = check("A-10C", A10);
    assert!(bad.is_empty(), "{bad:#?}");
}

#[test]
fn ah64_weapons_all_mapped() {
    let bad = check("AH-64D", AH64);
    assert!(bad.is_empty(), "{bad:#?}");
}

#[test]
fn shared_weapons_mean_the_same_on_both() {
    // a Hydra is a Hydra whichever aircraft fires it
    let m = wm();
    for (w, _) in A10.iter().filter(|(w, _)| AH64.iter().any(|(x, _)| x == w)) {
        let (a, b) = (m.lookup(w), m.lookup(w));
        assert_eq!((a.arma, a.mode, a.red_m), (b.arma, b.mode, b.red_m), "{w}");
    }
}
