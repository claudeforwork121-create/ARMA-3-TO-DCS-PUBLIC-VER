//! DCS <-> Arma coordinate transform. Same math and same `transform.json` as
//! `tools/bridge_transform.py` (design doc section 4).
//!
//! ```text
//! DCS -> Arma:  lat/lon --UTM--> E,N --(- origin)--> u,v --affine--> Arma x,y
//! Arma -> DCS:  Arma x,y --inverse affine--> u,v --(+ origin)--> E,N --UTM^-1--> lat/lon
//! ```

use serde::{Deserialize, Serialize};
use std::fmt;
use std::path::Path;

// ------------------------------------------------------------------ WGS-84 / UTM
const A: f64 = 6_378_137.0;
const F: f64 = 1.0 / 298.257_223_563;
const K0: f64 = 0.9996;
const E0: f64 = 500_000.0;
const N_SOUTH: f64 = 10_000_000.0;

struct Series {
    aa: f64,
    c: f64,
    alpha: [f64; 3],
    beta: [f64; 3],
    delta: [f64; 3],
}

fn series() -> Series {
    let n = F / (2.0 - F);
    let (n2, n3, n4) = (n * n, n * n * n, n * n * n * n);
    Series {
        aa: A / (1.0 + n) * (1.0 + n2 / 4.0 + n4 / 64.0),
        c: 2.0 * n.sqrt() / (1.0 + n),
        alpha: [
            n / 2.0 - 2.0 * n2 / 3.0 + 5.0 * n3 / 16.0,
            13.0 * n2 / 48.0 - 3.0 * n3 / 5.0,
            61.0 * n3 / 240.0,
        ],
        beta: [
            n / 2.0 - 2.0 * n2 / 3.0 + 37.0 * n3 / 96.0,
            n2 / 48.0 + n3 / 15.0,
            17.0 * n3 / 480.0,
        ],
        delta: [
            2.0 * n - 2.0 * n2 / 3.0 - 2.0 * n3,
            7.0 * n2 / 3.0 - 8.0 * n3 / 5.0,
            56.0 * n3 / 15.0,
        ],
    }
}

fn lon0(zone: u8) -> f64 {
    (zone as f64 * 6.0 - 183.0).to_radians()
}

/// WGS-84 degrees -> (easting, northing) metres.
pub fn ll_to_utm(lat: f64, lon: f64, zone: u8, north: bool) -> (f64, f64) {
    let s = series();
    let phi = lat.to_radians();
    let dl = lon.to_radians() - lon0(zone);
    let t = (phi.sin().atanh() - s.c * (s.c * phi.sin()).atanh()).sinh();
    let xi_p = t.atan2(dl.cos());
    let eta_p = (dl.sin() / (1.0 + t * t).sqrt()).atanh();
    let (mut e, mut n) = (eta_p, xi_p);
    for (j, a) in s.alpha.iter().enumerate() {
        let k = 2.0 * (j as f64 + 1.0);
        e += a * (k * xi_p).cos() * (k * eta_p).sinh();
        n += a * (k * xi_p).sin() * (k * eta_p).cosh();
    }
    (
        E0 + K0 * s.aa * e,
        K0 * s.aa * n + if north { 0.0 } else { N_SOUTH },
    )
}

/// (easting, northing) metres -> WGS-84 degrees.
pub fn utm_to_ll(easting: f64, northing: f64, zone: u8, north: bool) -> (f64, f64) {
    let s = series();
    let xi = (northing - if north { 0.0 } else { N_SOUTH }) / (K0 * s.aa);
    let eta = (easting - E0) / (K0 * s.aa);
    let (mut xi_p, mut eta_p) = (xi, eta);
    for (j, b) in s.beta.iter().enumerate() {
        let k = 2.0 * (j as f64 + 1.0);
        xi_p -= b * (k * xi).sin() * (k * eta).cosh();
        eta_p -= b * (k * xi).cos() * (k * eta).sinh();
    }
    let chi = (xi_p.sin() / eta_p.cosh()).asin();
    let mut phi = chi;
    for (j, d) in s.delta.iter().enumerate() {
        phi += d * (2.0 * (j as f64 + 1.0) * chi).sin();
    }
    let lam = lon0(zone) + eta_p.sinh().atan2(xi_p.cos());
    (phi.to_degrees(), lam.to_degrees())
}

// ------------------------------------------------------------------ errors
#[derive(Debug)]
pub enum TransformError {
    Io(std::io::Error),
    Json(serde_json::Error),
    Invalid(String),
}

impl fmt::Display for TransformError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            TransformError::Io(e) => write!(f, "transform.json: {e}"),
            TransformError::Json(e) => write!(f, "transform.json: {e}"),
            TransformError::Invalid(s) => write!(f, "transform.json: {s}"),
        }
    }
}

impl std::error::Error for TransformError {}

// ------------------------------------------------------------------ transform.json
#[derive(Debug, Clone, Serialize, Deserialize)]
struct TransformFile {
    version: u32,
    utm_zone: u8,
    #[serde(default = "default_hemi")]
    hemisphere: String,
    origin_e: f64,
    origin_n: f64,
    #[serde(default)]
    model: String,
    #[serde(default = "identity_rows")]
    affine: [[f64; 3]; 2],
    #[serde(default)]
    fit: serde_json::Value,
    #[serde(default)]
    notes: String,
}

fn default_hemi() -> String {
    "N".to_string()
}

fn identity_rows() -> [[f64; 3]; 2] {
    [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0]]
}

/// 2x3 affine: [x, y] = M * [u, v, 1]
pub type Affine = [[f64; 3]; 2];

fn apply(m: &Affine, u: f64, v: f64) -> (f64, f64) {
    (
        m[0][0] * u + m[0][1] * v + m[0][2],
        m[1][0] * u + m[1][1] * v + m[1][2],
    )
}

fn invert(m: &Affine) -> Option<Affine> {
    let [[a, b, c], [d, e, f]] = *m;
    let det = a * e - b * d;
    if det.abs() < 1e-12 {
        return None;
    }
    let (ia, ib, id, ie) = (e / det, -b / det, -d / det, a / det);
    Some([
        [ia, ib, -(ia * c + ib * f)],
        [id, ie, -(id * c + ie * f)],
    ])
}

/// The loaded, ready-to-use transform.
#[derive(Debug, Clone)]
pub struct Transform {
    pub utm_zone: u8,
    pub north: bool,
    pub origin_e: f64,
    pub origin_n: f64,
    pub model: String,
    affine: Affine,
    inverse: Affine,
}

impl Transform {
    pub fn new(utm_zone: u8, north: bool, origin_e: f64, origin_n: f64, affine: Affine) -> Result<Self, TransformError> {
        if !(1..=60).contains(&utm_zone) {
            return Err(TransformError::Invalid(format!("utm_zone {utm_zone} out of range")));
        }
        let inverse = invert(&affine).ok_or_else(|| TransformError::Invalid("affine matrix is singular".into()))?;
        Ok(Self { utm_zone, north, origin_e, origin_n, model: "affine".into(), affine, inverse })
    }

    pub fn from_json_str(s: &str) -> Result<Self, TransformError> {
        let f: TransformFile = serde_json::from_str(s).map_err(TransformError::Json)?;
        if f.version != 1 {
            return Err(TransformError::Invalid(format!("unsupported version {}", f.version)));
        }
        let north = match f.hemisphere.to_ascii_uppercase().as_str() {
            "N" => true,
            "S" => false,
            other => return Err(TransformError::Invalid(format!("hemisphere '{other}'"))),
        };
        let mut t = Self::new(f.utm_zone, north, f.origin_e, f.origin_n, f.affine)?;
        t.model = f.model;
        Ok(t)
    }

    pub fn load(path: impl AsRef<Path>) -> Result<Self, TransformError> {
        let s = std::fs::read_to_string(path).map_err(TransformError::Io)?;
        Self::from_json_str(&s)
    }

    /// DCS latitude/longitude (degrees) -> Arma world x (east), y (north) in metres.
    pub fn dcs_to_arma(&self, lat: f64, lon: f64) -> (f64, f64) {
        let (e, n) = ll_to_utm(lat, lon, self.utm_zone, self.north);
        apply(&self.affine, e - self.origin_e, n - self.origin_n)
    }

    /// Arma world x, y (metres) -> DCS latitude/longitude (degrees).
    pub fn arma_to_dcs(&self, x: f64, y: f64) -> (f64, f64) {
        let (u, v) = apply(&self.inverse, x, y);
        utm_to_ll(u + self.origin_e, v + self.origin_n, self.utm_zone, self.north)
    }

    /// Rotate a DCS true heading (degrees) into Arma's grid. The affine can include a
    /// small rotation, and UTM north isn't exactly true north (grid convergence).
    pub fn heading_dcs_to_arma(&self, lat: f64, lon: f64, heading_deg: f64) -> f64 {
        // Project a point 100 m along the heading and measure the angle in Arma.
        let (x0, y0) = self.dcs_to_arma(lat, lon);
        let h = heading_deg.to_radians();
        let dlat = 100.0 * h.cos() / 111_132.0;
        let dlon = 100.0 * h.sin() / (111_320.0 * lat.to_radians().cos());
        let (x1, y1) = self.dcs_to_arma(lat + dlat, lon + dlon);
        ((x1 - x0).atan2(y1 - y0).to_degrees() + 360.0) % 360.0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // (lat, lon, easting, northing) zone 38N, generated with pyproj (EPSG:32638)
    const REFERENCE: [(f64, f64, f64, f64); 4] = [
        (41.985, 44.115, 426688.8824753931, 4648489.553546209),
        (42.5, 43.0, 335664.7662851926, 4707231.214974218),
        (41.2, 46.0, 583847.3683362014, 4561441.339258447),
        (43.3, 42.0, 256661.19054441544, 4798501.303278661),
    ];

    #[test]
    fn utm_matches_pyproj() {
        for (lat, lon, e, n) in REFERENCE {
            let (e2, n2) = ll_to_utm(lat, lon, 38, true);
            assert!((e2 - e).abs() < 1e-3, "{lat},{lon}: E {e2} vs {e}");
            assert!((n2 - n).abs() < 1e-3, "{lat},{lon}: N {n2} vs {n}");
        }
    }

    #[test]
    fn utm_round_trip() {
        let mut lat = 40.0;
        while lat < 44.0 {
            let mut lon = 41.0;
            while lon < 47.0 {
                let (e, n) = ll_to_utm(lat, lon, 38, true);
                let (la, lo) = utm_to_ll(e, n, 38, true);
                assert!((la - lat).abs() * 111_000.0 < 1e-3);
                assert!((lo - lon).abs() * 111_000.0 * lat.to_radians().cos() < 1e-3);
                lon += 0.37;
            }
            lat += 0.23;
        }
    }

    #[test]
    fn arma_round_trip_with_affine() {
        let t = Transform::new(38, true, 418600.0, 4640400.0, [[1.0003, -0.0008, 12.0], [0.0009, 0.9995, -7.0]]).unwrap();
        let (x, y) = t.dcs_to_arma(41.985, 44.115);
        assert!(x > 0.0 && x < 16100.0 && y > 0.0 && y < 16100.0, "{x},{y}");
        let (lat, lon) = t.arma_to_dcs(x, y);
        assert!((lat - 41.985).abs() * 111_000.0 < 1e-3);
        assert!((lon - 44.115).abs() * 83_000.0 < 1e-3);
    }

    #[test]
    fn identity_json_loads() {
        let t = Transform::from_json_str(
            r#"{"version":1,"utm_zone":38,"hemisphere":"N","origin_e":418600,"origin_n":4640400}"#,
        )
        .unwrap();
        let (x, y) = t.dcs_to_arma(41.985, 44.115);
        assert!((x - 8088.88).abs() < 0.01 && (y - 8089.55).abs() < 0.01, "{x},{y}");
    }

    #[test]
    fn bad_json_rejected() {
        assert!(Transform::from_json_str(r#"{"version":2,"utm_zone":38,"origin_e":0,"origin_n":0}"#).is_err());
        assert!(Transform::from_json_str(r#"{"version":1,"utm_zone":99,"origin_e":0,"origin_n":0}"#).is_err());
        assert!(Transform::from_json_str(
            r#"{"version":1,"utm_zone":38,"origin_e":0,"origin_n":0,"affine":[[0,0,0],[0,0,0]]}"#
        )
        .is_err());
    }

    #[test]
    fn heading_north_is_near_zero() {
        let t = Transform::new(38, true, 418600.0, 4640400.0, [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0]]).unwrap();
        // Gori is ~0.9 deg west of the zone's central meridian: grid north differs from
        // true north by roughly -0.6 deg there, so true north reads ~0.6 deg in the grid.
        let h = t.heading_dcs_to_arma(41.985, 44.115, 0.0);
        let h = if h > 180.0 { h - 360.0 } else { h };
        assert!(h.abs() < 1.0, "{h}");
        let e = t.heading_dcs_to_arma(41.985, 44.115, 90.0);
        assert!((e - 90.0).abs() < 1.0, "{e}");
    }
}
