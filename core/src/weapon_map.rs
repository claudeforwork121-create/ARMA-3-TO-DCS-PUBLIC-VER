//! DCS weapon type name -> Arma ammo class (design doc section 8, Volume 4).
//!
//! `config/weapon_map.json`:
//! ```json
//! { "fallback": "Bo_Mk82",
//!   "map": { "GBU_12": { "arma": "Bo_GBU12_LGB", "red_m": 300 },
//!            "GAU8*":  { "arma": "B_30mm_HE",    "red_m": 120, "mode": "gun" } } }
//! ```
//! Keys match the DCS name case-insensitively with `-`, space and `.` treated as `_`.
//! A key ending in `*` is a prefix match; the longest matching key wins.
//! Entries whose Arma class is still "TBD" fall back, with a warning. Never drop a weapon.

use serde::Deserialize;
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct WeaponEntry {
    pub arma: String,
    #[serde(default)]
    pub red_m: Option<u32>,
    #[serde(default)]
    pub mode: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
struct WeaponFile {
    fallback: String,
    #[serde(default)]
    map: BTreeMap<String, WeaponEntry>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Mapped {
    pub arma: String,
    pub red_m: u32,
    /// "impact" (spawn at the impact point) or "gun" (walk rounds along the aim line)
    pub mode: String,
    /// true when the fallback was used: log it so the map gets filled in
    pub fallback: bool,
    pub key: Option<String>,
}

#[derive(Debug, Clone)]
pub struct WeaponMap {
    fallback: String,
    entries: Vec<(String, bool, WeaponEntry)>, // (normalised key without '*', is_prefix, entry)
}

fn norm(s: &str) -> String {
    s.trim()
        .chars()
        .map(|c| if c == '-' || c == ' ' || c == '.' { '_' } else { c.to_ascii_uppercase() })
        .collect()
}

impl WeaponMap {
    pub fn from_json_str(s: &str) -> Result<Self, String> {
        let f: WeaponFile = serde_json::from_str(s).map_err(|e| format!("weapon_map.json: {e}"))?;
        if f.fallback.trim().is_empty() {
            return Err("weapon_map.json: empty fallback".into());
        }
        let entries = f
            .map
            .into_iter()
            .map(|(k, v)| {
                let prefix = k.ends_with('*');
                (norm(k.trim_end_matches('*')), prefix, v)
            })
            .collect();
        Ok(Self { fallback: f.fallback, entries })
    }

    pub fn load(path: impl AsRef<Path>) -> Result<Self, String> {
        let s = std::fs::read_to_string(path.as_ref()).map_err(|e| format!("{}: {e}", path.as_ref().display()))?;
        Self::from_json_str(&s)
    }

    pub fn lookup(&self, dcs_type: &str) -> Mapped {
        let n = norm(dcs_type);
        let best = self
            .entries
            .iter()
            .filter(|(k, prefix, _)| if *prefix { n.starts_with(k.as_str()) } else { &n == k })
            .max_by_key(|(k, prefix, _)| (k.len(), !*prefix));
        match best {
            Some((k, _, e)) if !e.arma.trim().is_empty() && !e.arma.eq_ignore_ascii_case("TBD") => Mapped {
                arma: e.arma.clone(),
                red_m: e.red_m.unwrap_or(410),
                mode: e.mode.clone().unwrap_or_else(|| "impact".into()),
                fallback: false,
                key: Some(k.clone()),
            },
            Some((k, _, e)) => Mapped {
                arma: self.fallback.clone(),
                red_m: e.red_m.unwrap_or(410),
                mode: e.mode.clone().unwrap_or_else(|| "impact".into()),
                fallback: true,
                key: Some(k.clone()),
            },
            None => Mapped { arma: self.fallback.clone(), red_m: 410, mode: "impact".into(), fallback: true, key: None },
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const J: &str = r#"{
        "fallback": "Bo_Mk82",
        "map": {
            "GBU_12": { "arma": "Bo_GBU12_LGB", "red_m": 300 },
            "GBU_38": { "arma": "TBD", "red_m": 300 },
            "AGM_65*": { "arma": "M_Scalpel_AT", "red_m": 150 },
            "AGM_65K": { "arma": "M_Mo_mav_K", "red_m": 150 },
            "GAU8*": { "arma": "B_30mm_HE", "red_m": 120, "mode": "gun" }
        }}"#;

    #[test]
    fn exact_prefix_fallback() {
        let m = WeaponMap::from_json_str(J).unwrap();
        let g = m.lookup("GBU-12");
        assert_eq!((g.arma.as_str(), g.red_m, g.fallback), ("Bo_GBU12_LGB", 300, false));
        assert_eq!(m.lookup("AGM_65D").arma, "M_Scalpel_AT");
        assert_eq!(m.lookup("agm-65k").arma, "M_Mo_mav_K"); // exact beats prefix
        let gun = m.lookup("GAU8_30_HE");
        assert_eq!((gun.mode.as_str(), gun.red_m), ("gun", 120));
        let tbd = m.lookup("GBU_38");
        assert!(tbd.fallback);
        assert_eq!((tbd.arma.as_str(), tbd.red_m), ("Bo_Mk82", 300));
        let unk = m.lookup("SOMETHING_NEW");
        assert!(unk.fallback && unk.key.is_none());
    }

    #[test]
    fn repo_seed_loads() {
        let p = concat!(env!("CARGO_MANIFEST_DIR"), "/../config/weapon_map.json");
        let m = WeaponMap::load(p).expect("config/weapon_map.json must parse");
        assert_eq!(m.lookup("GBU_12").arma, "Bo_GBU12_LGB");
        // DCS type names (dcs-lua-datamine, 18 Dec 2026): none may fall through to the 500 lb fallback
        for (name, mode) in [
            ("AGM_114K", "impact"), ("AGM_114L", "impact"),
            ("AGR_20A", "impact"), ("AGR_20_M282", "impact"),
            ("HYDRA_70_M151", "impact"), ("HYDRA_70_M151_M433", "impact"), ("HYDRA_70_M229", "impact"),
            ("HYDRA_70_M156", "smoke"), ("HYDRA_70_M259", "smoke"),
            ("HYDRA_70_M257", "illum"), ("HYDRA_70_M274", "none"),
            ("M230_HEDP M789", "gun"), ("M230", "gun"),
        ] {
            let w = m.lookup(name);
            assert!(!w.fallback, "{name} fell back");
            assert_eq!(w.mode, mode, "{name}");
        }
    }
}
