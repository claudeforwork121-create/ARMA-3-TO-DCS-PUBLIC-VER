//! Rust must agree with the Python implementation (tools/bridge_transform.py) to 1 mm.
//! Fixture written by tools/gen_fixtures.py.

use bridge_core::Transform;
use serde_json::Value;

#[test]
fn rust_matches_python() {
    let raw = include_str!("fixtures/cross_check.json");
    let v: Value = serde_json::from_str(raw).unwrap();
    let t = Transform::from_json_str(&v["transform"].to_string()).unwrap();

    let mut worst: f64 = 0.0;
    for p in v["dcs_to_arma"].as_array().unwrap() {
        let p: Vec<f64> = p.as_array().unwrap().iter().map(|x| x.as_f64().unwrap()).collect();
        let (x, y) = t.dcs_to_arma(p[0], p[1]);
        worst = worst.max(((x - p[2]).powi(2) + (y - p[3]).powi(2)).sqrt());
    }
    assert!(worst < 1e-3, "dcs_to_arma worst {worst} m");

    let mut worst: f64 = 0.0;
    for p in v["arma_to_dcs"].as_array().unwrap() {
        let p: Vec<f64> = p.as_array().unwrap().iter().map(|x| x.as_f64().unwrap()).collect();
        let (lat, lon) = t.arma_to_dcs(p[0], p[1]);
        let dn = (lat - p[2]) * 111_000.0;
        let de = (lon - p[3]) * 111_000.0 * p[2].to_radians().cos();
        worst = worst.max((dn * dn + de * de).sqrt());
    }
    assert!(worst < 1e-3, "arma_to_dcs worst {worst} m");
}
