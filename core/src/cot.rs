//! TAK feed: Cursor-on-Target (CoT) events for real TAK apps (ATAK, WinTAK, iTAK) and TAK
//! servers. Copies the rival setup's live aircraft tracks on the JTAC's TAK screen
//! (Rival Bridge Analysis §6.2). Optional: off unless `tak.json` sets a target.
//!
//! What goes out:
//! - the DCS aircraft (from `jet`), as a friendly air track with callsign, course and speed;
//! - the JTAC's marks on their way to DCS (`laser`, `ir`, `strobe`, `smoke`), as map points
//!   that go stale on their own when the mark stops being refreshed.
//!
//! Where it goes ([`Target`]): UDP unicast or the TAK mesh multicast group
//! (239.2.3.1:6969, ATAK's default "SA multicast"), or a TCP stream to a TAK server's plain
//! CoT input (commonly port 8087). **VERIFY** the port on the server you use; TLS (8089) isn't
//! supported here.

use serde::Deserialize;
use serde_json::Value;
use std::io::Write;
use std::net::{SocketAddr, TcpStream, ToSocketAddrs, UdpSocket};
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

/// CoT types (MIL-STD-2525 atoms as TAK uses them).
pub mod kind {
    pub const FRIENDLY_FIXED_WING: &str = "a-f-A-M-F";
    pub const FRIENDLY_ROTARY: &str = "a-f-A-M-H";
    /// a point of interest / spot marker
    pub const SPOT: &str = "b-m-p-s-m";
    /// sensor point of interest (laser spot, pointer)
    pub const SPI: &str = "b-m-p-s-p-i";
}

/// "unknown" for ce/le/hae, as CoT uses it
pub const UNKNOWN: f64 = 9_999_999.0;

#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct TakConfig {
    /// "udp:239.2.3.1:6969", "udp:192.168.1.20:4242" or "tcp:takserver.lan:8087"
    pub target: String,
    /// Added to every uid so several bridges don't collide on one server.
    #[serde(default = "default_prefix")]
    pub uid_prefix: String,
    /// Most aircraft updates a second.
    #[serde(default = "default_rate")]
    pub air_hz: f64,
    /// Seconds before TAK greys out an aircraft that stopped updating.
    #[serde(default = "default_air_stale")]
    pub air_stale_s: f64,
    /// Seconds a mark stays on the map without a refresh.
    #[serde(default = "default_mark_stale")]
    pub mark_stale_s: f64,
}
fn default_prefix() -> String {
    "armabridge".into()
}
fn default_rate() -> f64 {
    1.0
}
fn default_air_stale() -> f64 {
    15.0
}
fn default_mark_stale() -> f64 {
    30.0
}

impl TakConfig {
    pub fn parse(json: &str) -> Result<Self, String> {
        let c: TakConfig = serde_json::from_str(json).map_err(|e| format!("tak.json: {e}"))?;
        Target::parse(&c.target)?;
        if !(c.air_hz > 0.0 && c.air_hz <= 10.0) {
            return Err("tak.json: air_hz must be in (0, 10]".into());
        }
        Ok(c)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum Target {
    Udp(String),
    Tcp(String),
}

impl Target {
    pub fn parse(s: &str) -> Result<Self, String> {
        let (scheme, rest) = s.split_once(':').ok_or("target needs udp: or tcp:")?;
        if rest.rsplit_once(':').and_then(|(_, p)| p.parse::<u16>().ok()).is_none() {
            return Err(format!("target '{s}' needs host:port"));
        }
        match scheme {
            "udp" => Ok(Target::Udp(rest.into())),
            "tcp" => Ok(Target::Tcp(rest.into())),
            _ => Err(format!("target '{s}': use udp: or tcp:")),
        }
    }
}

// ------------------------------------------------------------------ time

/// CoT time: "2026-12-23T17:04:05.123Z".
pub fn iso_utc(t: SystemTime) -> String {
    let d = t.duration_since(UNIX_EPOCH).unwrap_or_default();
    let secs = d.as_secs() as i64;
    let ms = d.subsec_millis();
    let days = secs.div_euclid(86_400);
    let sod = secs.rem_euclid(86_400);
    let (y, m, dd) = civil_from_days(days);
    format!("{y:04}-{m:02}-{dd:02}T{:02}:{:02}:{:02}.{ms:03}Z", sod / 3600, sod % 3600 / 60, sod % 60)
}

/// Days since 1970-01-01 -> (year, month, day). Howard Hinnant's algorithm.
fn civil_from_days(z: i64) -> (i64, u32, u32) {
    let z = z + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    (if m <= 2 { y + 1 } else { y }, m, d)
}

fn esc(s: &str) -> String {
    s.chars()
        .filter(|c| !c.is_control())
        .map(|c| match c {
            '&' => "&amp;".to_string(),
            '<' => "&lt;".to_string(),
            '>' => "&gt;".to_string(),
            '"' => "&quot;".to_string(),
            '\'' => "&apos;".to_string(),
            c => c.to_string(),
        })
        .collect()
}

fn f(v: f64, places: usize) -> String {
    if v.is_finite() { format!("{v:.places$}") } else { format!("{UNKNOWN:.1}") }
}

// ------------------------------------------------------------------ events

#[derive(Debug, Clone, PartialEq)]
pub struct CotEvent {
    pub uid: String,
    pub kind: String,
    pub lat: f64,
    pub lon: f64,
    /// metres above the ellipsoid, or [`UNKNOWN`]
    pub hae: f64,
    pub callsign: String,
    /// degrees true, m/s
    pub track: Option<(f64, f64)>,
    pub remarks: String,
    /// argb colour for spot markers, e.g. -65536 for red
    pub color: Option<i32>,
    pub stale_s: f64,
}

impl CotEvent {
    pub fn to_xml(&self, now: SystemTime) -> String {
        let t = iso_utc(now);
        let stale = iso_utc(now + Duration::from_secs_f64(self.stale_s.max(1.0)));
        let mut detail = format!("<contact callsign=\"{}\"/>", esc(&self.callsign));
        if let Some((course, speed)) = self.track {
            detail.push_str(&format!("<track course=\"{}\" speed=\"{}\"/>", f(course, 1), f(speed, 1)));
        }
        if let Some(c) = self.color {
            detail.push_str(&format!("<color argb=\"{c}\"/>"));
        }
        if !self.remarks.is_empty() {
            detail.push_str(&format!("<remarks>{}</remarks>", esc(&self.remarks)));
        }
        format!(
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><event version=\"2.0\" uid=\"{}\" type=\"{}\" how=\"m-g\" time=\"{t}\" start=\"{t}\" stale=\"{stale}\"><point lat=\"{}\" lon=\"{}\" hae=\"{}\" ce=\"10.0\" le=\"{}\"/><detail>{detail}</detail></event>",
            esc(&self.uid),
            esc(&self.kind),
            f(self.lat, 7),
            f(self.lon, 7),
            f(self.hae, 1),
            if self.hae == UNKNOWN { f(UNKNOWN, 1) } else { "10.0".into() },
        )
    }
}

/// A DCS aircraft track. `hdg_rad` true heading; `vel` [north, east, up] m/s; `alt_msl` metres
/// (used as HAE: close enough for a map symbol; the geoid offset is tens of metres at most).
pub fn aircraft(cfg: &TakConfig, id: &str, callsign: &str, rotary: bool, lat: f64, lon: f64, alt_msl: Option<f64>, hdg_rad: f64, vel: [f64; 3]) -> CotEvent {
    let speed = (vel[0] * vel[0] + vel[1] * vel[1]).sqrt();
    let course = if speed > 1.0 { vel[1].atan2(vel[0]).to_degrees().rem_euclid(360.0) } else { hdg_rad.to_degrees().rem_euclid(360.0) };
    CotEvent {
        uid: format!("{}-air-{}", cfg.uid_prefix, id),
        kind: (if rotary { kind::FRIENDLY_ROTARY } else { kind::FRIENDLY_FIXED_WING }).into(),
        lat,
        lon,
        hae: alt_msl.unwrap_or(UNKNOWN),
        callsign: callsign.into(),
        track: Some((course, speed)),
        remarks: "DCS".into(),
        color: None,
        stale_s: cfg.air_stale_s,
    }
}

/// A mark from an Arma -> DCS wire message (after `arma_to_wire`, so it has lat/lon).
/// `who` names the sender (e.g. the JTAC's name) when the message carries one.
pub fn mark_from_wire(cfg: &TakConfig, wire: &str) -> Option<CotEvent> {
    let v: Value = serde_json::from_str(wire).ok()?;
    let t = v.get("t")?.as_str()?;
    let lat = v.get("lat")?.as_f64()?;
    let lon = v.get("lon")?.as_f64()?;
    let who = v.get("who").and_then(Value::as_str).unwrap_or("JTAC");
    let id = v.get("id").map(|x| x.to_string().trim_matches('"').to_string()).unwrap_or_else(|| who.replace(' ', "_"));
    let (kind, callsign, remarks, color) = match t {
        "laser" => {
            let code = v.get("code").and_then(Value::as_u64).unwrap_or(0);
            (kind::SPI, format!("LASER {code}"), format!("{who} laser, code {code}"), Some(-65536))
        }
        "ir" => (kind::SPI, "IR POINTER".into(), format!("{who} IR pointer"), Some(-16711936)),
        "strobe" => (kind::SPOT, "IR STROBE".into(), format!("{who} IR strobe (friendly position)"), Some(-16776961)),
        "smoke" => {
            let c = v.get("color").and_then(Value::as_str).unwrap_or("white").to_lowercase();
            let argb = match c.as_str() {
                "red" => -65536,
                "green" => -16711936,
                "blue" => -16776961,
                "purple" | "violet" => -8388480,
                "yellow" | "orange" => -256,
                _ => -1,
            };
            (kind::SPOT, format!("SMOKE {}", c.to_uppercase()), format!("{c} smoke"), Some(argb))
        }
        _ => return None,
    };
    Some(CotEvent { uid: format!("{}-{t}-{id}", cfg.uid_prefix), kind: kind.into(), lat, lon, hae: UNKNOWN, callsign, track: None, remarks, color, stale_s: cfg.mark_stale_s })
}

// ------------------------------------------------------------------ sending

/// Sends CoT to the configured target. TCP reconnects at most every 5 s; nothing here blocks
/// the caller for long (connect timeout 1 s, write timeout 0.5 s).
pub struct CotSender {
    pub cfg: TakConfig,
    target: Target,
    udp: Option<(UdpSocket, SocketAddr)>,
    tcp: Mutex<(Option<TcpStream>, Option<Instant>)>,
    last_air: Mutex<std::collections::HashMap<String, Instant>>,
    pub sent: std::sync::atomic::AtomicU64,
    pub errors: std::sync::atomic::AtomicU64,
}

impl CotSender {
    pub fn new(cfg: TakConfig) -> std::io::Result<Self> {
        let target = Target::parse(&cfg.target).map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidInput, e))?;
        let udp = match &target {
            Target::Udp(a) => {
                let addr = a.to_socket_addrs()?.next().ok_or_else(|| std::io::Error::new(std::io::ErrorKind::NotFound, "no address"))?;
                let s = UdpSocket::bind(if addr.is_ipv4() { "0.0.0.0:0" } else { "[::]:0" })?;
                if let SocketAddr::V4(v4) = addr {
                    if v4.ip().is_multicast() {
                        s.set_multicast_ttl_v4(1)?;
                    }
                }
                Some((s, addr))
            }
            Target::Tcp(_) => None,
        };
        Ok(CotSender { cfg, target, udp, tcp: Mutex::new((None, None)), last_air: Mutex::new(Default::default()), sent: 0.into(), errors: 0.into() })
    }

    /// Rate-limit per aircraft id (air_hz); true if this update should go out now.
    pub fn air_due(&self, id: &str) -> bool {
        let mut m = self.last_air.lock().unwrap();
        let gap = Duration::from_secs_f64(1.0 / self.cfg.air_hz);
        match m.get(id) {
            Some(t) if t.elapsed() < gap => false,
            _ => {
                m.insert(id.to_string(), Instant::now());
                true
            }
        }
    }

    pub fn send(&self, ev: &CotEvent) {
        use std::sync::atomic::Ordering::Relaxed;
        let xml = ev.to_xml(SystemTime::now());
        let ok = match &self.target {
            Target::Udp(_) => self.udp.as_ref().map(|(s, a)| s.send_to(xml.as_bytes(), a).is_ok()).unwrap_or(false),
            Target::Tcp(addr) => {
                let mut g = self.tcp.lock().unwrap();
                if g.0.is_none() && g.1.is_none_or(|t| t.elapsed() > Duration::from_secs(5)) {
                    g.1 = Some(Instant::now());
                    g.0 = addr
                        .to_socket_addrs()
                        .ok()
                        .and_then(|mut a| a.next())
                        .and_then(|a| TcpStream::connect_timeout(&a, Duration::from_secs(1)).ok())
                        .inspect(|s| {
                            let _ = s.set_write_timeout(Some(Duration::from_millis(500)));
                        });
                }
                match g.0.as_mut().map(|s| s.write_all(xml.as_bytes())) {
                    Some(Ok(())) => true,
                    Some(Err(_)) => {
                        g.0 = None;
                        false
                    }
                    None => false,
                }
            }
        };
        if ok { self.sent.fetch_add(1, Relaxed) } else { self.errors.fetch_add(1, Relaxed) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;
    use std::net::TcpListener;

    fn cfg(target: &str) -> TakConfig {
        TakConfig::parse(&format!(r#"{{"target":"{target}"}}"#)).unwrap()
    }

    #[test]
    fn iso_times() {
        assert_eq!(iso_utc(UNIX_EPOCH), "1970-01-01T00:00:00.000Z");
        // 2026-12-23 17:04:05.123 UTC
        let t = UNIX_EPOCH + Duration::from_millis(1_798_045_445_123);
        assert_eq!(iso_utc(t), "2026-12-23T17:04:05.123Z");
        // leap day
        assert_eq!(iso_utc(UNIX_EPOCH + Duration::from_secs(951_782_400)), "2000-02-29T00:00:00.000Z");
    }

    #[test]
    fn config_checks() {
        assert!(TakConfig::parse(r#"{"target":"udp:239.2.3.1:6969"}"#).is_ok());
        assert!(TakConfig::parse(r#"{"target":"tcp:tak.lan:8087","air_hz":2}"#).is_ok());
        assert!(TakConfig::parse(r#"{"target":"http:x:1"}"#).is_err());
        assert!(TakConfig::parse(r#"{"target":"udp:nohost"}"#).is_err());
        assert!(TakConfig::parse(r#"{"target":"udp:a:1","air_hz":0}"#).is_err());
    }

    #[test]
    fn aircraft_event_xml() {
        let c = cfg("udp:127.0.0.1:6969");
        // flying east at 100 m/s, 3000 m
        let e = aircraft(&c, "1", "HAWG 11 <A-10>", false, 41.9, 44.1, Some(3000.0), 0.0, [0.0, 100.0, 0.0]);
        let x = e.to_xml(UNIX_EPOCH + Duration::from_secs(1_798_045_445));
        assert!(x.contains(r#"uid="armabridge-air-1""#));
        assert!(x.contains(r#"type="a-f-A-M-F""#));
        assert!(x.contains(r#"time="2026-12-23T17:04:05.000Z""#));
        assert!(x.contains(r#"stale="2026-12-23T17:04:20.000Z""#), "{x}");
        assert!(x.contains(r#"lat="41.9000000" lon="44.1000000" hae="3000.0""#));
        assert!(x.contains(r#"<track course="90.0" speed="100.0"/>"#));
        assert!(x.contains("HAWG 11 &lt;A-10&gt;"), "callsign escaped");
        // hovering: course falls back to heading
        let h = aircraft(&c, "2", "OUTLAW 41", true, 41.9, 44.1, None, std::f64::consts::PI, [0.0, 0.0, 0.0]);
        let hx = h.to_xml(UNIX_EPOCH);
        assert!(hx.contains(r#"type="a-f-A-M-H""#) && hx.contains(r#"course="180.0""#));
        assert!(hx.contains(r#"hae="9999999.0""#) && hx.contains(r#"le="9999999.0""#), "unknown altitude");
    }

    #[test]
    fn marks_from_wire_messages() {
        let c = cfg("udp:127.0.0.1:6969");
        let l = mark_from_wire(&c, r#"{"t":"laser","lat":41.98,"lon":44.11,"code":1688,"seq":1,"ts":2}"#).unwrap();
        assert_eq!(l.kind, kind::SPI);
        assert_eq!(l.callsign, "LASER 1688");
        let s = mark_from_wire(&c, r#"{"t":"smoke","lat":41.98,"lon":44.11,"color":"Red"}"#).unwrap();
        assert_eq!((s.callsign.as_str(), s.color), ("SMOKE RED", Some(-65536)));
        assert!(mark_from_wire(&c, r#"{"t":"strobe","lat":1,"lon":2,"who":"VOODOO 21"}"#).unwrap().remarks.contains("VOODOO 21"));
        assert!(mark_from_wire(&c, r#"{"t":"unit","lat":1,"lon":2}"#).is_none(), "units aren't marks");
        assert!(mark_from_wire(&c, r#"{"t":"laseroff"}"#).is_none());
        assert!(mark_from_wire(&c, "junk").is_none());
    }

    #[test]
    fn rate_limit_per_aircraft() {
        let s = CotSender::new(cfg("udp:127.0.0.1:9")).unwrap();
        assert!(s.air_due("1"));
        assert!(!s.air_due("1"));
        assert!(s.air_due("2"), "separate aircraft, separate limits");
    }

    #[test]
    fn udp_and_tcp_delivery() {
        let rx = UdpSocket::bind("127.0.0.1:0").unwrap();
        rx.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        let s = CotSender::new(cfg(&format!("udp:{}", rx.local_addr().unwrap()))).unwrap();
        s.send(&aircraft(&s.cfg, "1", "HAWG 11", false, 41.9, 44.1, Some(3000.0), 0.0, [0.0; 3]));
        let mut b = [0u8; 4096];
        let n = rx.recv(&mut b).unwrap();
        assert!(std::str::from_utf8(&b[..n]).unwrap().starts_with("<?xml"));

        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let t = CotSender::new(cfg(&format!("tcp:{}", l.local_addr().unwrap()))).unwrap();
        t.send(&aircraft(&t.cfg, "1", "HAWG 11", false, 41.9, 44.1, Some(3000.0), 0.0, [0.0; 3]));
        let (mut conn, _) = l.accept().unwrap();
        conn.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        let n = conn.read(&mut b).unwrap();
        assert!(std::str::from_utf8(&b[..n]).unwrap().contains("HAWG 11"));
        assert_eq!(t.sent.load(std::sync::atomic::Ordering::Relaxed), 1);

        // nobody listening: counted as an error, no panic, no long block
        let dead = CotSender::new(cfg("tcp:127.0.0.1:1")).unwrap();
        let t0 = Instant::now();
        dead.send(&aircraft(&dead.cfg, "1", "X", false, 0.0, 0.0, None, 0.0, [0.0; 3]));
        dead.send(&aircraft(&dead.cfg, "1", "X", false, 0.0, 0.0, None, 0.0, [0.0; 3]));
        assert!(t0.elapsed() < Duration::from_secs(3));
        assert_eq!(dead.errors.load(std::sync::atomic::Ordering::Relaxed), 2);
    }
}
