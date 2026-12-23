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
    /// `dver`: DCS version; `cal`: turret/sight calibration state from Export.lua
    /// ("ok", "unchecked", "stale" = calibrated on another DCS version, "suspect" = readings out of range, "none")
    Hello { seq: u64, ts: f64, #[serde(default)] ver: String, #[serde(default)] map: String, #[serde(default)] pilot: String, #[serde(default)] airframe: String,
            #[serde(default)] dver: String, #[serde(default)] cal: String },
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
        /// Turret gun angles in degrees, relative to the airframe (right and up positive).
        /// Sent by ArmaBridgeExport.lua only for an airframe with a calibrated turret (AH-64D).
        #[serde(default)]
        gaz: Option<f64>,
        #[serde(default)]
        gel: Option<f64>,
        /// Sight (AH-64D TADS) line of sight in degrees from the nose, and whether its laser is firing.
        #[serde(default)]
        taz: Option<f64>,
        #[serde(default)]
        tel: Option<f64>,
        #[serde(default)]
        las: bool,
        /// Altitude above sea level, metres (for the TAK feed). Older Export.lua leaves it out.
        #[serde(default)]
        alt: Option<f64>,
    },
    Wshot { seq: u64, ts: f64, id: u64, #[serde(rename = "type")] wtype: String, #[serde(default)] cat: String, lat: f64, lon: f64, #[serde(default)] agl: f64 },
    Wpos { seq: u64, ts: f64, id: u64, lat: f64, lon: f64, agl: f64, #[serde(default = "zero3")] vel: [f64; 3] },
    /// `agl` and `vel` give the last height and direction, so Arma can hit a wall or window.
    /// Zero `vel` (an older mission script) means "straight down".
    Wimp { seq: u64, ts: f64, id: u64, #[serde(rename = "type")] wtype: String, lat: f64, lon: f64, #[serde(default)] agl: f64, #[serde(default = "zero3")] vel: [f64; 3] },
    Gun { seq: u64, ts: f64, on: bool, #[serde(rename = "type", default)] wtype: String },
    Jetdead { seq: u64, ts: f64, #[serde(default)] cause: String },
    /// Countermeasures released since the last one (from Export.lua's LoGetSnares counts).
    Cm { seq: u64, ts: f64, #[serde(default)] flare: u32, #[serde(default)] chaff: u32 },
    /// From the mission script: the loaded DCS map (env.mission.theatre).
    /// `up`: mission time (goes back to ~0 when the mission restarts); `lag`: worst scheduler
    /// lateness in the last few seconds, about DCS's frame time when it is busy
    Mission { seq: u64, ts: f64, #[serde(default)] map: String, #[serde(default)] up: f64, #[serde(default)] lag: f64 },
    /// From the mission script: DCS's own buildings near the aircraft, [lat, lon, height m] each.
    Bldg { seq: u64, ts: f64, #[serde(default)] pts: Vec<[f64; 3]> },
    /// From the mission script (server telemetry): another player aircraft on the DCS server,
    /// not the one Arma draws. `uid` DCS unit id, `cs` player or group name, `af` DCS type,
    /// `alt` sea level m, `hdg` radians true, `vel` [north, east, up] m/s. Goes to TAK and to Arma's log.
    Air { seq: u64, ts: f64, uid: u64, #[serde(default)] cs: String, #[serde(default)] af: String, lat: f64, lon: f64,
          #[serde(default)] alt: f64, #[serde(default)] hdg: f64, #[serde(default = "zero3")] vel: [f64; 3] },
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
            | DcsMsg::Jetdead { seq, .. }
            | DcsMsg::Cm { seq, .. }
            | DcsMsg::Mission { seq, .. }
            | DcsMsg::Bldg { seq, .. }
            | DcsMsg::Air { seq, .. } => *seq,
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
            | DcsMsg::Jetdead { ts, .. }
            | DcsMsg::Cm { ts, .. }
            | DcsMsg::Mission { ts, .. }
            | DcsMsg::Bldg { ts, .. }
            | DcsMsg::Air { ts, .. } => *ts,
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
            DcsMsg::Hello { .. } | DcsMsg::Jet { .. } | DcsMsg::Cm { .. } => 0,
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
            DcsMsg::Jet { ts, lat, lon, agl, hdg, pitch, bank, vel, gear, flaps, gaz, gel, taz, tel, .. } => {
                ll(*lat, *lon)?;
                fin(&[*ts, *agl, *hdg, *pitch, *bank, vel[0], vel[1], vel[2], *gear, *flaps])?;
                // half a pair is a sender bug; angles past straight back or straight up are garbage
                let pair = |a: &Option<f64>, e: &Option<f64>, what: &str| -> Result<(), String> {
                    match (a, e) {
                        (None, None) => Ok(()),
                        (Some(a), Some(e)) if a.is_finite() && e.is_finite() && a.abs() <= 180.0 && e.abs() <= 90.0 => Ok(()),
                        _ => Err(format!("{what} angles need both, within +/-180 and +/-90")),
                    }
                };
                pair(gaz, gel, "turret (gaz, gel)")?;
                pair(taz, tel, "sight (taz, tel)")
            }
            DcsMsg::Wshot { ts, lat, lon, agl, .. } => {
                ll(*lat, *lon)?;
                fin(&[*ts, *agl])
            }
            DcsMsg::Wpos { ts, lat, lon, agl, vel, .. } => {
                ll(*lat, *lon)?;
                fin(&[*ts, *agl, vel[0], vel[1], vel[2]])
            }
            DcsMsg::Wimp { ts, lat, lon, agl, vel, .. } => {
                ll(*lat, *lon)?;
                fin(&[*ts, *agl, vel[0], vel[1], vel[2]])
            }
            DcsMsg::Hello { ts, .. } | DcsMsg::Gun { ts, .. } | DcsMsg::Jetdead { ts, .. } | DcsMsg::Cm { ts, .. } => fin(&[*ts]),
            DcsMsg::Mission { ts, up, lag, .. } => fin(&[*ts, *up, *lag]),
            DcsMsg::Bldg { ts, pts, .. } => {
                fin(&[*ts])?;
                for p in pts {
                    ll(p[0], p[1])?;
                    fin(&[p[2]])?;
                }
                Ok(())
            }
            DcsMsg::Air { ts, lat, lon, alt, hdg, vel, .. } => {
                ll(*lat, *lon)?;
                fin(&[*ts, *alt, *hdg, vel[0], vel[1], vel[2]])
            }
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
        DcsMsg::Hello { ver, pilot, airframe, map, dver, cal, .. } => ("hello", format!("[{},{},{},{},{},{}]", q(ver), q(pilot), q(airframe), q(map), q(dver), q(cal))),
        DcsMsg::Jet { seq, ts, lat, lon, agl, hdg, pitch, bank, vel, gear, flaps, ab, gaz, gel, taz, tel, las, .. } => {
            let (x, y) = tf.dcs_to_arma(*lat, *lon);
            let h = tf.heading_dcs_to_arma(*lat, *lon, hdg.to_degrees());
            let v = rot_vel(tf, *lat, *lon, *vel);
            // Turret and sight angles are relative to the airframe, so they need no map rotation.
            // They go after everything else so the existing indexes don't move: index 12 is the
            // turret [az, el] or [], index 13 the sight [az, el, laser on] or []. With neither,
            // nothing is added (the array is as before).
            let tur = match (gaz, gel) {
                (Some(a), Some(e)) => format!("[{a:.2},{e:.2}]"),
                _ => "[]".into(),
            };
            let sight = match (taz, tel) {
                (Some(a), Some(e)) => format!(",[{a:.2},{e:.2},{las}]"),
                _ => String::new(),
            };
            let tur = if tur == "[]" && sight.is_empty() { String::new() } else { format!(",{tur}{sight}") };
            (
                "jet",
                format!(
                    "[{},{:.2},{:.2},{:.2},{:.3},{:.3},{:.3},[{:.2},{:.2},{:.2}],{:.3},{:.2},{:.2},{}{}]",
                    seq, x, y, agl, h, pitch.to_degrees(), bank.to_degrees(), v[0], v[1], v[2], ts, gear, flaps, ab, tur
                ),
            )
        }
        DcsMsg::Wshot { id, wtype, cat, lat, lon, agl, .. } => {
            let (x, y) = tf.dcs_to_arma(*lat, *lon);
            // the mapped Arma ammo and mode come along so Arma can draw the weapon in flight
            let m = wm.lookup(wtype);
            ("wshot", format!("[{},{},{},{:.2},{:.2},{:.2},{},{},{}]", id, q(wtype), q(cat), x, y, agl, q(&m.arma), q(&m.mode), m.fallback))
        }
        DcsMsg::Wpos { id, lat, lon, agl, vel, .. } => {
            let (x, y) = tf.dcs_to_arma(*lat, *lon);
            let v = rot_vel(tf, *lat, *lon, *vel);
            ("wpos", format!("[{},{:.2},{:.2},{:.2},[{:.2},{:.2},{:.2}]]", id, x, y, agl, v[0], v[1], v[2]))
        }
        DcsMsg::Wimp { id, wtype, lat, lon, agl, vel, .. } => {
            let (x, y) = tf.dcs_to_arma(*lat, *lon);
            let v = rot_vel(tf, *lat, *lon, *vel);
            let m = wm.lookup(wtype);
            (
                "wimp",
                format!(
                    "[{},{},{},{:.2},{:.2},{},{},{},{:.2},[{:.2},{:.2},{:.2}]]",
                    id, q(wtype), q(&m.arma), x, y, m.red_m, q(&m.mode), m.fallback, agl, v[0], v[1], v[2]
                ),
            )
        }
        DcsMsg::Gun { on, wtype, .. } => {
            let m = wm.lookup(if wtype.is_empty() { "GAU8" } else { wtype });
            ("gun", format!("[{},{},{},{}]", on, q(wtype), q(&m.arma), m.fallback))
        }
        DcsMsg::Jetdead { cause, .. } => ("jetdead", format!("[{}]", q(cause))),
        DcsMsg::Cm { flare, chaff, .. } => ("cm", format!("[{flare},{chaff}]")),
        DcsMsg::Mission { map, up, lag, .. } => ("mission", format!("[{},{:.1},{:.3}]", q(map), up, lag)),
        DcsMsg::Bldg { pts, .. } => {
            let items: Vec<String> = pts
                .iter()
                .map(|p| {
                    let (x, y) = tf.dcs_to_arma(p[0], p[1]);
                    format!("[{x:.1},{y:.1},{:.0}]", p[2])
                })
                .collect();
            ("bldg", format!("[{}]", items.join(",")))
        }
        DcsMsg::Air { uid, cs, af, lat, lon, alt, hdg, vel, .. } => {
            let (x, y) = tf.dcs_to_arma(*lat, *lon);
            let h = tf.heading_dcs_to_arma(*lat, *lon, hdg.to_degrees());
            let v = rot_vel(tf, *lat, *lon, *vel);
            ("air", format!("[{},{},{},{:.1},{:.1},{:.1},{:.1},[{:.1},{:.1},{:.1}]]", uid, q(cs), q(af), x, y, alt, h, v[0], v[1], v[2]))
        }
    }
}

const ARMA_TYPES: &[&str] = &["laser", "laseroff", "ir", "iroff", "strobe", "strobeoff", "smoke", "unit", "unitgone", "static", "hit", "notice", "mwarn", "hb"];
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
    // a mirrored unit's lead point (where it will be shortly), converted like its position, so DCS
    // can walk or drive it there at the right speed and heading
    if t == "unit" {
        if let (Some(lx), Some(ly)) = (o.get("lx").and_then(Value::as_f64), o.get("ly").and_then(Value::as_f64)) {
            o.remove("lx");
            o.remove("ly");
            let (lat, lon) = tf.arma_to_dcs(lx, ly);
            if lat.is_finite() && lon.is_finite() && (-90.0..=90.0).contains(&lat) && (-180.0..=180.0).contains(&lon) {
                o.insert("llat".into(), Value::from((lat * 1e7).round() / 1e7));
                o.insert("llon".into(), Value::from((lon * 1e7).round() / 1e7));
            }
        }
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
            r#"{"t":"cm","seq":8,"ts":31,"flare":2}"#,
            r#"{"t":"mission","seq":9,"ts":1,"map":"Caucasus"}"#,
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
    fn jet_turret_angles() {
        let base = r#""t":"jet","seq":9,"ts":1,"lat":41.984185,"lon":44.113938,"agl":30,"hdg":0,"pitch":0,"bank":0"#;
        // no turret: the array is exactly as before (12 items)
        let (_, d) = to_sqf(&DcsMsg::parse(format!("{{{base}}}").as_bytes()).unwrap(), &tf(), &wm());
        assert!(d.ends_with(",0.00,0.00,0]"), "{d}");
        // turret: appended as [az, el], unrotated
        let (_, d) = to_sqf(&DcsMsg::parse(format!("{{{base},\"gaz\":-35.5,\"gel\":-12.25}}").as_bytes()).unwrap(), &tf(), &wm());
        assert!(d.ends_with(",0,[-35.50,-12.25]]"), "{d}");
        // half a turret, or impossible angles, is rejected
        assert!(DcsMsg::parse(format!("{{{base},\"gaz\":10}}").as_bytes()).is_err());
        assert!(DcsMsg::parse(format!("{{{base},\"gaz\":10,\"gel\":95}}").as_bytes()).is_err());
        assert!(DcsMsg::parse(format!("{{{base},\"gaz\":400,\"gel\":0}}").as_bytes()).is_err());
        // sight without turret: turret slot left empty so the sight is always index 13
        let (_, d) = to_sqf(&DcsMsg::parse(format!("{{{base},\"taz\":12,\"tel\":-8.5,\"las\":true}}").as_bytes()).unwrap(), &tf(), &wm());
        assert!(d.ends_with(",0,[],[12.00,-8.50,true]]"), "{d}");
        let (_, d) = to_sqf(&DcsMsg::parse(format!("{{{base},\"gaz\":1,\"gel\":2,\"taz\":3,\"tel\":4}}").as_bytes()).unwrap(), &tf(), &wm());
        assert!(d.ends_with(",0,[1.00,2.00],[3.00,4.00,false]]"), "{d}");
        assert!(DcsMsg::parse(format!("{{{base},\"taz\":3}}").as_bytes()).is_err());
    }

    #[test]
    fn shot_carries_ammo_and_countermeasures() {
        let (f, d) = to_sqf(&DcsMsg::parse(br#"{"t":"wshot","seq":3,"ts":2,"id":77,"type":"GBU_12","cat":"bomb","lat":41.98,"lon":44.11,"agl":1500}"#).unwrap(), &tf(), &wm());
        assert_eq!(f, "wshot");
        assert!(d.ends_with(r#","Bo_GBU12_LGB","impact",false]"#), "{d}");
        let cm = DcsMsg::parse(br#"{"t":"cm","seq":8,"ts":31,"flare":2,"chaff":1}"#).unwrap();
        assert_eq!(cm.stream(), 0);
        assert_eq!(to_sqf(&cm, &tf(), &wm()), ("cm", "[2,1]".to_string()));
        let mi = DcsMsg::parse(br#"{"t":"mission","seq":3,"ts":1,"map":"Caucasus"}"#).unwrap();
        assert_eq!(mi.stream(), 1);
        assert_eq!(to_sqf(&mi, &tf(), &wm()), ("mission", r#"["Caucasus",0.0,0.000]"#.to_string()));
        let mi = DcsMsg::parse(br#"{"t":"mission","seq":3,"ts":1,"map":"Caucasus","up":61.27,"lag":0.0417}"#).unwrap();
        assert_eq!(to_sqf(&mi, &tf(), &wm()).1, r#"["Caucasus",61.3,0.042]"#);
        let h = DcsMsg::parse(br#"{"t":"hello","seq":1,"ts":0,"airframe":"AH-64D_BLK_II","dver":"2.9.10.4160","cal":"stale"}"#).unwrap();
        assert_eq!(to_sqf(&h, &tf(), &wm()).1, r#"["","","AH-64D_BLK_II","","2.9.10.4160","stale"]"#);
        let b = DcsMsg::parse(br#"{"t":"bldg","seq":4,"ts":2,"pts":[[41.984185,44.113938,9],[41.984185,44.113938,12.4]]}"#).unwrap();
        assert_eq!(b.stream(), 1);
        let (f, d) = to_sqf(&b, &tf(), &wm());
        assert_eq!(f, "bldg");
        assert!(d.starts_with("[[8000.") && d.ends_with(",12]]") && d.matches('[').count() == 3, "{d}");
        assert!(DcsMsg::parse(br#"{"t":"bldg","seq":5,"ts":2,"pts":[[95,44,9]]}"#).is_err());
    }

    #[test]
    fn wimp_uses_weapon_map() {
        let m = DcsMsg::parse(br#"{"t":"wimp","seq":5,"ts":20,"id":77,"type":"GBU-12","lat":41.984185,"lon":44.113938}"#).unwrap();
        let (_, d) = to_sqf(&m, &tf(), &wm());
        assert!(d.contains("\"Bo_GBU12_LGB\",") && d.ends_with(",300,\"impact\",false,0.00,[0.00,0.00,0.00]]"), "{d}");
        let g = DcsMsg::parse(br#"{"t":"gun","seq":6,"ts":21,"on":true,"type":"GAU8_30_HE"}"#).unwrap();
        let (_, d) = to_sqf(&g, &tf(), &wm());
        assert_eq!(d, "[true,\"GAU8_30_HE\",\"Bo_Mk82\",true]");
    }

    #[test]
    fn impact_height_and_direction() {
        // flying east and down, last seen 6 m up: height and direction reach Arma in its own axes
        let m = DcsMsg::parse(br#"{"t":"wimp","seq":5,"ts":20,"id":77,"type":"GBU_12","lat":41.984185,"lon":44.113938,"agl":6,"vel":[0,300,-80]}"#).unwrap();
        let (_, d) = to_sqf(&m, &tf(), &wm());
        let tail: Vec<f64> = d.rsplit(",false,").next().unwrap().replace(['[', ']'], "").split(',').map(|s| s.parse().unwrap()).collect();
        assert_eq!(tail[0], 6.0);
        assert!((tail[1] - 300.0).abs() < 1.0 && tail[2].abs() < 6.0 && tail[3] == -80.0, "{d}");
        assert!(DcsMsg::parse(br#"{"t":"wimp","seq":1,"ts":1,"id":1,"type":"x","lat":41.9,"lon":44.1,"vel":[1e300,0,0]}"#).is_err());
        // the laser spot's height goes through untouched
        let w = arma_to_wire(r#"{"t":"laser","id":"a","x":8000,"y":8000,"h":5.5,"code":1688}"#, &tf(), 1, 0.0).unwrap();
        assert!(w.contains("\"h\":5.5"), "{w}");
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

        // a mission restart 20 s in: seq 600 -> 3, ts 20 -> 0.5. By seq alone it would be stale.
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
        // a unit's lead point is converted too
        let w = arma_to_wire(r#"{"t":"unit","id":3,"side":"red","kind":"inf_rifle","x":8000,"y":8000,"lx":8000,"ly":8010}"#, &tf(), 1, 0.0).unwrap();
        let v: Value = serde_json::from_str(&w).unwrap();
        assert!(v.get("lx").is_none() && v.get("x").is_none());
        let north = (v["llat"].as_f64().unwrap() - v["lat"].as_f64().unwrap()) * 111_000.0;
        assert!((north - 10.0).abs() < 0.5, "{w}");
        assert!((v["llon"].as_f64().unwrap() - v["lon"].as_f64().unwrap()).abs() < 1e-5, "{w}");
    }

    #[test]
    fn other_aircraft_on_the_server() {
        let m = DcsMsg::parse(br#"{"t":"air","seq":9,"ts":3,"uid":16777472,"cs":"VIPER 21","af":"F-16C_50","lat":41.98,"lon":44.11,"alt":4500,"hdg":1.57,"vel":[0,200,0]}"#).unwrap();
        assert_eq!(m.stream(), 1, "from the mission script");
        let (f, d) = to_sqf(&m, &tf(), &wm());
        assert_eq!(f, "air");
        assert!(d.starts_with("[16777472,\"VIPER 21\",\"F-16C_50\","), "{d}");
        assert!(DcsMsg::parse(br#"{"t":"air","seq":1,"ts":1,"uid":1,"lat":95,"lon":44}"#).is_err());
        assert!(DcsMsg::parse(br#"{"t":"air","seq":1,"ts":1,"lat":41,"lon":44}"#).is_err(), "uid is required");
    }

}
