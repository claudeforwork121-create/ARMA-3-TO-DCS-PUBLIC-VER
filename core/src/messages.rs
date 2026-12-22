//! Wire messages (design doc section 5) and their conversion for each side.
//!
//! DCS -> Arma: [`DcsMsg`] parsed from UDP, turned into an SQF array string by
//! [`to_sqf`] (positions already in Arma x,y; headings in Arma degrees).
//!
//! Arma -> DCS: SQF hands the extension a JSON object with Arma `x`,`y`;
//! [`arma_to_wire`] validates it, converts x,y to lat/lon, stamps seq/ts and
//! returns the datagram text.

use crate::transform::Transform;
use crate::weapon_map::WeaponMap;
use serde::Deserialize;
use serde_json::{Map, Value};

pub const MAX_DATAGRAM: usize = 1200;

fn zero3() -> [f64; 3] {
    [0.0; 3]
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(tag = "t", rename_all = "lowercase")]
pub enum DcsMsg {
    Hello { seq: u64, ts: f64, #[serde(default)] ver: String, #[serde(default)] map: String, #[serde(default)] pilot: String, #[serde(default)] airframe: String },
    Jet {
        seq: u64,
        ts: f64,
        lat: f64,
        lon: f64,
        agl: f64,
        /// radians, true heading
        hdg: f64,
        pitch: f64,
        bank: f64,
        /// [north, east, up] m/s
        #[serde(default = "zero3")]
        vel: [f64; 3],
        #[serde(default)]
        gear: f64,
        #[serde(default)]
        flaps: f64,
        #[serde(default)]
        ab: u8,
    },
    Wshot { seq: u64, ts: f64, id: u64, #[serde(rename = "type")] wtype: String, #[serde(default)] cat: String, lat: f64, lon: f64, #[serde(default)] agl: f64 },
    Wpos { seq: u64, ts: f64, id: u64, lat: f64, lon: f64, agl: f64, #[serde(default = "zero3")] vel: [f64; 3] },
    Wimp { seq: u64, ts: f64, id: u64, #[serde(rename = "type")] wtype: String, lat: f64, lon: f64 },
    Gun { seq: u64, ts: f64, on: bool, #[serde(rename = "type", default)] wtype: String },
    Jetdead { seq: u64, ts: f64, #[serde(default)] cause: String },
}

impl DcsMsg {
    pub fn seq(&self) -> u64 {
        match self {
            DcsMsg::Hello { seq, .. }
            | DcsMsg::Jet { seq, .. }
            | DcsMsg::Wshot { seq, .. }
            | DcsMsg::Wpos { seq, .. }
            | DcsMsg::Wimp { seq, .. }
            | DcsMsg::Gun { seq, .. }
            | DcsMsg::Jetdead { seq, .. } => *seq,
        }
    }
    pub fn ts(&self) -> f64 {
        match self {
            DcsMsg::Hello { ts, .. }
            | DcsMsg::Jet { ts, .. }
            | DcsMsg::Wshot { ts, .. }
            | DcsMsg::Wpos { ts, .. }
            | DcsMsg::Wimp { ts, .. }
            | DcsMsg::Gun { ts, .. }
            | DcsMsg::Jetdead { ts, .. } => *ts,
        }
    }
    pub fn parse(bytes: &[u8]) -> Result<Self, String> {
        let m: Self = serde_json::from_slice(bytes).map_err(|e| e.to_string())?;
        m.check()?;
        Ok(m)
    }

    /// Which DCS script sent it. Export.lua (jet, hello) and the mission script (weapons,
    /// gun, jetdead) are separate Lua states with their own seq counters, so each needs its
    /// own [`SeqTracker`].
    pub fn stream(&self) -> usize {
        match self {
            DcsMsg::Hello { .. } | DcsMsg::Jet { .. } => 0,
            _ => 1,
        }
    }

    /// Reject values no real DCS state produces (they would turn into garbage SQF numbers).
    fn check(&self) -> Result<(), String> {
        let ll = |lat: f64, lon: f64| -> Result<(), String> {
            if (-90.0..=90.0).contains(&lat) && (-180.0..=180.0).contains(&lon) {
                Ok(())
            } else {
                Err(format!("position out of range ({lat}, {lon})"))
            }
        };
        let fin = |vals: &[f64]| -> Result<(), String> {
            if vals.iter().all(|v| v.is_finite() && v.abs() < 1e7) {
                Ok(())
            } else {
                Err("number out of range".into())
            }
        };
        match self {
            DcsMsg::Jet { ts, lat, lon, agl, hdg, pitch, bank, vel, gear, flaps, .. } => {
                ll(*lat, *lon)?;
                fin(&[*ts, *agl, *hdg, *pitch, *bank, vel[0], vel[1], vel[2], *gear, *flaps])
            }
            DcsMsg::Wshot { ts, lat, lon, agl, .. } => {
                ll(*lat, *lon)?;
                fin(&[*ts, *agl])
            }
            DcsMsg::Wpos { ts, lat, lon, agl, vel, .. } => {
                ll(*lat, *lon)?;
                fin(&[*ts, *agl, vel[0], vel[1], vel[2]])
            }
            DcsMsg::Wimp { ts, lat, lon, .. } => {
                ll(*lat, *lon)?;
                fin(&[*ts])
            }
            DcsMsg::Hello { ts, .. } | DcsMsg::Gun { ts, .. } | DcsMsg::Jetdead { ts, .. } => fin(&[*ts]),
        }
    }
}

/// Drops out-of-order datagrams; accepts a big backwards jump as a sender restart.
#[derive(Debug, Default)]
pub struct SeqTracker {
    last: Option<u64>,
    last_ts: Option<f64>,
}

impl SeqTracker {
    pub fn accept(&mut self, seq: u64) -> bool {
        match self.last {
            Some(l) if seq <= l && l - seq < 1000 => false,
            _ => {
                self.last = Some(seq);
                true
            }
        }
    }

    /// Like [`accept`](Self::accept), but also sees a restart by the DCS time stamp: when the
    /// mission restarts, `seq` and `ts` both start again near 0. Going by `seq` alone, everything
    /// up to the old count (about 30 a second of the old session) was dropped as stale.
    pub fn accept_ts(&mut self, seq: u64, ts: f64) -> bool {
        if let Some(lt) = self.last_ts {
            if ts < lt - 2.0 {
                self.last = None;
            }
        }
        let ok = self.accept(seq);
        if ok {
            self.last_ts = Some(ts);
        }
        ok
    }
}

fn q(s: &str) -> String {
    format!("\"{}\"", s.replace('"', "\"\""))
}

/// Rotate a DCS [north, east] vector into Arma [x, y] using the transform's local rotation.
fn rot_vel(tf: &Transform, lat: f64, lon: f64, v: [f64; 3]) -> [f64; 3] {
    let d = (tf.heading_dcs_to_arma(lat, lon, 0.0)).to_radians();
    let (n, e) = (v[0], v[1]);
    let x = e * d.cos() + n * d.sin();
    let y = n * d.cos() - e * d.sin();
    [x, y, v[2]]
}

/// SQF callback (function name, data) for a DCS message. Jet carries the sender's
/// `ts` so SQF can compute age against its own estimate of the DCS clock.
pub fn to_sqf(msg: &DcsMsg, tf: &Transform, wm: &WeaponMap) -> (&'static str, String) {
    match msg {
        DcsMsg::Hello { ver, pilot, airframe, map, .. } => ("hello", format!("[{},{},{},{}]", q(ver), q(pilot), q(airframe), q(map))),
        DcsMsg::Jet { seq, ts, lat, lon, agl, hdg, pitch, bank, vel, gear, flaps, ab } => {
            let (x, y) = tf.dcs_to_arma(*lat, *lon);
            let h = tf.heading_dcs_to_arma(*lat, *lon, hdg.to_degrees());
            let v = rot_vel(tf, *lat, *lon, *vel);
            (
                "jet",
                format!(
                    "[{},{:.2},{:.2},{:.2},{:.3},{:.3},{:.3},[{:.2},{:.2},{:.2}],{:.3},{:.2},{:.2},{}]",
                    seq, x, y, agl, h, pitch.to_degrees(), bank.to_degrees(), v[0], v[1], v[2], ts, gear, flaps, ab
                ),
            )
        }
        DcsMsg::Wshot { id, wtype, cat, lat, lon, agl, .. } => {
            let (x, y) = tf.dcs_to_arma(*lat, *lon);
            ("wshot", format!("[{},{},{},{:.2},{:.2},{:.2}]", id, q(wtype), q(cat), x, y, agl))
        }
        DcsMsg::Wpos { id, lat, lon, agl, vel, .. } => {
            let (x, y) = tf.dcs_to_arma(*lat, *lon);
            let v = rot_vel(tf, *lat, *lon, *vel);
            ("wpos", format!("[{},{:.2},{:.2},{:.2},[{:.2},{:.2},{:.2}]]", id, x, y, agl, v[0], v[1], v[2]))
        }
        DcsMsg::Wimp { id, wtype, lat, lon, .. } => {
            let (x, y) = tf.dcs_to_arma(*lat, *lon);
            let m = wm.lookup(wtype);
            ("wimp", format!("[{},{},{},{:.2},{:.2},{},{},{}]", id, q(wtype), q(&m.arma), x, y, m.red_m, q(&m.mode), m.fallback))
        }
        DcsMsg::Gun { on, wtype, .. } => {
            let m = wm.lookup(if wtype.is_empty() { "GAU8" } else { wtype });
            ("gun", format!("[{},{},{},{}]", on, q(wtype), q(&m.arma), m.fallback))
        }
        DcsMsg::Jetdead { cause, .. } => ("jetdead", format!("[{}]", q(cause))),
    }
}

const ARMA_TYPES: &[&str] = &["laser", "laseroff", "ir", "iroff", "strobe", "strobeoff", "smoke", "unit", "unitgone", "static", "hit", "notice"];
const NEEDS_XY: &[&str] = &["laser", "ir", "strobe", "smoke", "unit", "static"];

/// Validate an Arma -> DCS message from SQF, convert x,y to lat/lon, stamp seq/ts.
pub fn arma_to_wire(json: &str, tf: &Transform, seq: u64, ts: f64) -> Result<String, String> {
    let v: Value = serde_json::from_str(json).map_err(|e| format!("bad json: {e}"))?;
    let mut o: Map<String, Value> = match v {
        Value::Object(o) => o,
        _ => return Err("not an object".into()),
    };
    let t = o.get("t").and_then(Value::as_str).ok_or("missing t")?.to_string();
    if !ARMA_TYPES.contains(&t.as_str()) {
        return Err(format!("unknown type '{t}'"));
    }
    if NEEDS_XY.contains(&t.as_str()) {
        let x = o.remove("x").and_then(|v| v.as_f64()).ok_or("missing x")?;
        let y = o.remove("y").and_then(|v| v.as_f64()).ok_or("missing y")?;
        let (lat, lon) = tf.arma_to_dcs(x, y);
        if !(lat.is_finite() && lon.is_finite() && (-90.0..=90.0).contains(&lat) && (-180.0..=180.0).contains(&lon)) {
            return Err(format!("position off the map (x {x}, y {y})"));
        }
        o.insert("lat".into(), Value::from((lat * 1e7).round() / 1e7));
        o.insert("lon".into(), Value::from((lon * 1e7).round() / 1e7));
    }
    if t == "laser" {
        // Any whole number goes through. Whether DCS can use it is decided on the DCS side
        // (bridge_ms.lua: 1111-1788, no 0 or 9), which falls back to 1688 and tells the pilot.
        // Rejecting it here would drop the laser silently instead. SQF numbers are floats,
        // so 1688.0 counts as whole.
        let code = o
            .get("code")
            .and_then(|v| v.as_u64().or_else(|| v.as_f64().filter(|f| f.fract() == 0.0 && (0.0..1e6).contains(f)).map(|f| f as u64)))
            .ok_or("laser needs a whole-number code")?;
        o.insert("code".into(), Value::from(code));
    }
    if t == "strobe" {
        // flash (default) or steady; anything else is a sender bug, not a silent default
        match o.get("mode").and_then(Value::as_str) {
            None | Some("flash") | Some("steady") => {}
            Some(m) => return Err(format!("invalid strobe mode '{m}'")),
        }
    }
    if t == "notice" && o.get("text").and_then(Value::as_str).is_none_or(str::is_empty) {
        return Err("notice needs text".into());
    }
    o.insert("seq".into(), Value::from(seq));
    o.insert("ts".into(), Value::from((ts * 1000.0).round() / 1000.0));
    let out = serde_json::to_string(&Value::Object(o)).map_err(|e| e.to_string())?;
    if out.len() > MAX_DATAGRAM {
        return Err(format!("datagram too big ({} bytes)", out.len()));
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tf() -> Transform {
        Transform::from_json_str(include_str!("../../config/transform.json")).unwrap()
    }
    fn wm() -> WeaponMap {
        WeaponMap::from_json_str(r#"{"fallback":"Bo_Mk82","map":{"GBU_12":{"arma":"Bo_GBU12_LGB","red_m":300},"GAU8*":{"arma":"TBD","red_m":120,"mode":"gun"}}}"#).unwrap()
    }

    #[test]
    fn parse_all_dcs_types() {
        let samples = [
            r#"{"t":"hello","seq":1,"ts":0,"ver":"1","map":"Caucasus","pilot":"x","airframe":"A-10C_2"}"#,
            r#"{"t":"jet","seq":2,"ts":1.5,"lat":41.98,"lon":44.11,"agl":1500,"hdg":1.57,"pitch":0,"bank":0,"vel":[0,150,0]}"#,
            r#"{"t":"wshot","seq":3,"ts":2,"id":77,"type":"GBU_12","cat":"bomb","lat":41.98,"lon":44.11,"agl":1500}"#,
            r#"{"t":"wpos","seq":4,"ts":2.1,"id":77,"lat":41.98,"lon":44.11,"agl":1400,"vel":[0,140,-20]}"#,
            r#"{"t":"wimp","seq":5,"ts":20,"id":77,"type":"GBU_12","lat":41.97,"lon":44.12}"#,
            r#"{"t":"gun","seq":6,"ts":21,"on":true,"type":"GAU8_30_HE"}"#,
            r#"{"t":"jetdead","seq":7,"ts":30,"cause":"SA-18"}"#,
        ];
        for s in samples {
            DcsMsg::parse(s.as_bytes()).unwrap_or_else(|e| panic!("{s}: {e}"));
        }
        assert!(DcsMsg::parse(br#"{"t":"nope","seq":1}"#).is_err());
        assert!(DcsMsg::parse(br#"{"t":"jet","seq":1}"#).is_err());
        // impossible values are refused instead of becoming garbage SQF numbers
        assert!(DcsMsg::parse(br#"{"t":"jet","seq":1,"ts":1,"lat":91,"lon":44,"agl":1,"hdg":0,"pitch":0,"bank":0}"#).is_err());
        assert!(DcsMsg::parse(br#"{"t":"jet","seq":1,"ts":1,"lat":1e300,"lon":44,"agl":1,"hdg":0,"pitch":0,"bank":0}"#).is_err());
        assert!(DcsMsg::parse(br#"{"t":"wimp","seq":1,"ts":1,"id":1,"type":"x","lat":41.9,"lon":200}"#).is_err());
        assert!(DcsMsg::parse(br#"{"t":"wpos","seq":1,"ts":1,"id":1,"lat":41.9,"lon":44.1,"agl":1e300}"#).is_err());
    }

    #[test]
    fn streams() {
        let jet = DcsMsg::parse(br#"{"t":"jet","seq":1,"ts":1,"lat":41.9,"lon":44.1,"agl":1,"hdg":0,"pitch":0,"bank":0}"#).unwrap();
        let hello = DcsMsg::parse(br#"{"t":"hello","seq":1,"ts":0}"#).unwrap();
        let wimp = DcsMsg::parse(br#"{"t":"wimp","seq":1,"ts":1,"id":1,"type":"x","lat":41.9,"lon":44.1}"#).unwrap();
        let gun = DcsMsg::parse(br#"{"t":"gun","seq":1,"ts":1,"on":true}"#).unwrap();
        assert_eq!((jet.stream(), hello.stream()), (0, 0));
        assert_eq!((wimp.stream(), gun.stream()), (1, 1));
    }

    #[test]
    fn jet_to_sqf_positions_and_heading() {
        // box centre, heading east (pi/2), flying east at 150 m/s
        let m = DcsMsg::parse(br#"{"t":"jet","seq":9,"ts":1,"lat":41.984185,"lon":44.113938,"agl":1000,"hdg":1.5707963,"pitch":0,"bank":0,"vel":[0,150,0]}"#).unwrap();
        let (f, d) = to_sqf(&m, &tf(), &wm());
        assert_eq!(f, "jet");
        let v: Vec<f64> = d.trim_matches(|c| c == '[' || c == ']').replace(['[', ']'], "").split(',').map(|s| s.parse().unwrap()).collect();
        assert!((v[1] - 8000.0).abs() < 2.0 && (v[2] - 8000.0).abs() < 2.0, "{d}");
        // UTM grid convergence near 44.11E in zone 38 (CM 45E) is under 1 degree
        assert!((v[4] - 90.0).abs() < 1.0, "heading {}", v[4]);
        assert!((v[7] - 150.0).abs() < 3.0 && v[8].abs() < 3.0, "vel {d}");
    }

    #[test]
    fn wimp_uses_weapon_map() {
        let m = DcsMsg::parse(br#"{"t":"wimp","seq":5,"ts":20,"id":77,"type":"GBU-12","lat":41.984185,"lon":44.113938}"#).unwrap();
        let (_, d) = to_sqf(&m, &tf(), &wm());
        assert!(d.contains("\"Bo_GBU12_LGB\",") && d.ends_with(",300,\"impact\",false]"), "{d}");
        let g = DcsMsg::parse(br#"{"t":"gun","seq":6,"ts":21,"on":true,"type":"GAU8_30_HE"}"#).unwrap();
        let (_, d) = to_sqf(&g, &tf(), &wm());
        assert_eq!(d, "[true,\"GAU8_30_HE\",\"Bo_Mk82\",true]");
    }

    #[test]
    fn seq_tracker() {
        let mut s = SeqTracker::default();
        assert!(s.accept(10));
        assert!(!s.accept(9));
        assert!(!s.accept(10));
        assert!(s.accept(11));
        assert!(s.accept(100_000));
        assert!(s.accept(1)); // restart
        // a mission restart after a short session (seq under 1000) is seen by the time stamp
        let mut s = SeqTracker::default();
        assert!(s.accept_ts(600, 20.0));
        assert!(!s.accept_ts(599, 19.97)); // ordinary late packet still dropped
        assert!(s.accept_ts(3, 0.5));
        assert!(s.accept_ts(4, 0.53));
        assert!(!s.accept_ts(4, 0.53));
    }

    #[test]
    fn arma_wire_conversion() {
        let t = tf();
        let out = arma_to_wire(r#"{"t":"laser","id":"SABER 11","x":8000,"y":8000,"code":1688}"#, &t, 5, 12.3456).unwrap();
        let v: Value = serde_json::from_str(&out).unwrap();
        assert!((v["lat"].as_f64().unwrap() - 41.984185).abs() < 1e-4);
        assert!(v.get("x").is_none() && v["seq"] == 5 && v["code"] == 1688);
        // every whole-number code reaches DCS, which decides (and falls back to 1688 with a warning)
        for c in ["1111", "1488", "1999", "1589", "1688.0"] {
            let w = arma_to_wire(&format!(r#"{{"t":"laser","id":"a","x":1,"y":1,"code":{c}}}"#), &t, 1, 0.0).unwrap();
            let v: Value = serde_json::from_str(&w).unwrap();
            assert_eq!(v["code"].as_u64().unwrap().to_string(), c.trim_end_matches(".0"), "{w}");
        }
        assert!(arma_to_wire(r#"{"t":"laser","id":"a","x":1,"y":1,"code":"1688"}"#, &t, 1, 0.0).is_err());
        assert!(arma_to_wire(r#"{"t":"laser","id":"a","x":1,"y":1,"code":1688.5}"#, &t, 1, 0.0).is_err());
        assert!(arma_to_wire(r#"{"t":"laser","id":"a","x":1,"y":1}"#, &t, 1, 0.0).is_err());
        // positions that fall off the earth are refused, not sent as "lat":null
        assert!(arma_to_wire(r#"{"t":"smoke","x":1e12,"y":1e12,"color":"red"}"#, &t, 1, 0.0).is_err());
        assert!(arma_to_wire(r#"{"t":"bogus"}"#, &t, 1, 0.0).is_err());
        // IR strobe: position converted like the other spots; mode checked; off needs no position
        let st = arma_to_wire(r#"{"t":"strobe","id":"SABER 11","x":8000,"y":8000,"mode":"flash"}"#, &t, 2, 1.0).unwrap();
        let sv: Value = serde_json::from_str(&st).unwrap();
        assert!((sv["lat"].as_f64().unwrap() - 41.984185).abs() < 1e-4 && sv.get("x").is_none() && sv["mode"] == "flash");
        assert!(arma_to_wire(r#"{"t":"strobe","id":"a","x":1,"y":1}"#, &t, 1, 0.0).is_ok());
        assert!(arma_to_wire(r#"{"t":"strobe","id":"a","x":1,"y":1,"mode":"rapid"}"#, &t, 1, 0.0).is_err());
        assert!(arma_to_wire(r#"{"t":"strobe","id":"a","mode":"flash"}"#, &t, 1, 0.0).is_err());
        assert!(arma_to_wire(r#"{"t":"strobeoff","id":"a"}"#, &t, 1, 0.0).is_ok());
        assert!(arma_to_wire(r#"{"t":"smoke","color":"green"}"#, &t, 1, 0.0).is_err());
        assert!(arma_to_wire(r#"{"t":"notice","text":"BINGO"}"#, &t, 1, 0.0).is_ok());
        assert!(arma_to_wire(r#"{"t":"notice","text":""}"#, &t, 1, 0.0).is_err());
        let big = format!(r#"{{"t":"notice","text":"{}"}}"#, "x".repeat(1300));
        assert!(arma_to_wire(&big, &t, 1, 0.0).is_err());
    }
}
