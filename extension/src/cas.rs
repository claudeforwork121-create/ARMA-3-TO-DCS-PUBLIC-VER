//! AI CAS / ISR link between the voice service (voice/service.py) and Arma.
//!
//! Works without DCS: it has its own sockets, separate from the DCS bridge.
//!   voice service --UDP 127.0.0.1:49510--> extension --callback "cas"--> arma/ai_cas SQF
//!   arma/ai_cas SQF --"cas_send"--> extension --UDP 127.0.0.1:49511--> voice service
//!
//! Incoming JSON objects are flattened into an SQF array of [key, value] pairs, nested
//! keys joined with '.', so SQF can do `createHashMapFromArray parseSimpleArray _data`:
//!   {"t":"cas_task","hdg":270,"mark":{"type":"laser","code":1688},"restr":{"fah":[240,300]}}
//!   -> [["t","cas_task"],["hdg",270],["mark.type","laser"],["mark.code",1688],["restr.fah",[240,300]]]
//! The callback function name is the message's "t" (cas_task, cas_cmd, isr_task).

use serde_json::Value;
use std::net::{SocketAddr, UdpSocket};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Arc;
use std::time::Duration;

pub const KNOWN: [&str; 3] = ["cas_task", "cas_cmd", "isr_task"];

#[derive(Default)]
pub struct CasStats {
    pub received: AtomicU64,
    pub bad: AtomicU64,
    pub sent: AtomicU64,
    pub send_errors: AtomicU64,
}

pub struct CasLink {
    running: Arc<AtomicBool>,
    out: UdpSocket,
    voice: SocketAddr,
    pub stats: Arc<CasStats>,
    pub local_port: u16,
    thread: Option<std::thread::JoinHandle<()>>,
}

fn sqf_str(s: &str) -> String {
    format!("\"{}\"", s.replace('"', "\"\""))
}

fn sqf_value(v: &Value) -> String {
    match v {
        Value::Null => "\"\"".into(),
        Value::Bool(b) => b.to_string(),
        Value::Number(n) => n.as_f64().map(|f| if f.fract() == 0.0 && f.abs() < 1e15 { format!("{}", f as i64) } else { format!("{f}") }).unwrap_or_else(|| "0".into()),
        Value::String(s) => sqf_str(s),
        Value::Array(a) => format!("[{}]", a.iter().map(sqf_value).collect::<Vec<_>>().join(",")),
        Value::Object(_) => sqf_str(&v.to_string()),
    }
}

fn flatten(prefix: &str, v: &Value, out: &mut Vec<String>) {
    if let Value::Object(m) = v {
        for (k, val) in m {
            let key = if prefix.is_empty() { k.clone() } else { format!("{prefix}.{k}") };
            if val.is_object() {
                flatten(&key, val, out);
            } else {
                out.push(format!("[{},{}]", sqf_str(&key), sqf_value(val)));
            }
        }
    }
}

/// JSON text from the voice service -> (callback function, SQF pairs array).
pub fn to_sqf_pairs(json: &[u8]) -> Result<(String, String), String> {
    let v: Value = serde_json::from_slice(json).map_err(|e| format!("bad json: {e}"))?;
    let t = v.get("t").and_then(Value::as_str).ok_or("no \"t\"")?.to_string();
    if !KNOWN.contains(&t.as_str()) {
        return Err(format!("unknown message type {t}"));
    }
    let mut parts = Vec::new();
    flatten("", &v, &mut parts);
    Ok((t, format!("[{}]", parts.join(","))))
}

/// SQF -> voice: must be a JSON object with "t":"cas_event" (or "isr_event").
pub fn check_event(json: &str) -> Result<(), String> {
    let v: Value = serde_json::from_str(json).map_err(|e| format!("bad json: {e}"))?;
    match v.get("t").and_then(Value::as_str) {
        Some("cas_event") | Some("isr_event") => Ok(()),
        _ => Err("event needs \"t\":\"cas_event\" or \"isr_event\"".into()),
    }
}

impl CasLink {
    pub fn start<F>(listen_port: u16, voice: SocketAddr, deliver: F) -> std::io::Result<Self>
    where
        F: Fn(String, String) + Send + 'static,
    {
        let sock = UdpSocket::bind(("127.0.0.1", listen_port))?;
        sock.set_read_timeout(Some(Duration::from_millis(200)))?;
        let local_port = sock.local_addr()?.port();
        let out = UdpSocket::bind(("127.0.0.1", 0))?;
        let running = Arc::new(AtomicBool::new(true));
        let stats = Arc::new(CasStats::default());
        let thread;
        {
            let (running, stats) = (running.clone(), stats.clone());
            thread = std::thread::spawn(move || {
                let mut buf = vec![0u8; 65536];   // the largest UDP datagram, so nothing is cut short
                while running.load(Ordering::SeqCst) {
                    let n = match sock.recv(&mut buf) {
                        Ok(n) => n,
                        // the timeout that lets the loop see `running`
                        Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => continue,
                        // anything else is counted, so cas_stats shows it
                        Err(_) => {
                            stats.received.fetch_add(1, Ordering::Relaxed);
                            stats.bad.fetch_add(1, Ordering::Relaxed);
                            continue;
                        }
                    };
                    stats.received.fetch_add(1, Ordering::Relaxed);
                    // a panic must not end this thread (the pilot would go quiet): counted as bad
                    let ok = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| match to_sqf_pairs(&buf[..n]) {
                        Ok((f, d)) => {
                            deliver(f, d);
                            true
                        }
                        Err(_) => false,
                    }))
                    .unwrap_or(false);
                    if !ok {
                        stats.bad.fetch_add(1, Ordering::Relaxed);
                    }
                }
            });
        }
        Ok(Self { running, out, voice, stats, local_port, thread: Some(thread) })
    }

    pub fn send(&self, json: &str) -> String {
        if let Err(e) = check_event(json) {
            self.stats.send_errors.fetch_add(1, Ordering::Relaxed);
            return e;
        }
        match self.out.send_to(json.as_bytes(), self.voice) {
            Ok(_) => {
                self.stats.sent.fetch_add(1, Ordering::Relaxed);
                "ok".into()
            }
            Err(e) => {
                self.stats.send_errors.fetch_add(1, Ordering::Relaxed);
                format!("send error: {e}")
            }
        }
    }

    pub fn stats_sqf(&self) -> String {
        let l = |a: &AtomicU64| a.load(Ordering::Relaxed);
        format!("[{},{},{},{}]", l(&self.stats.received), l(&self.stats.bad), l(&self.stats.sent), l(&self.stats.send_errors))
    }

    pub fn stop(&self) {
        self.running.store(false, Ordering::SeqCst);
    }
}

impl Drop for CasLink {
    /// Stops the thread and waits for it, so the port is free for the next mission.
    fn drop(&mut self) {
        self.stop();
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc;

    #[test]
    fn flattens_nineline() {
        let (f, d) = to_sqf_pairs(br#"{"t":"cas_task","phase":"9line","hdg":270,"dist_nm":6.2,"ip":{"type":"IP","name":"A"},"grid":{"digits":"123456"},"mark":{"type":"laser","code":1688},"restr":{"fah":[240,300]},"note":"say \"hi\""}"#).unwrap();
        assert_eq!(f, "cas_task");
        assert!(d.contains(r#"["hdg",270]"#), "{d}");
        assert!(d.contains(r#"["dist_nm",6.2]"#), "{d}");
        assert!(d.contains(r#"["ip.name","A"]"#), "{d}");
        assert!(d.contains(r#"["grid.digits","123456"]"#), "{d}");
        assert!(d.contains(r#"["mark.code",1688]"#), "{d}");
        assert!(d.contains(r#"["restr.fah",[240,300]]"#), "{d}");
        assert!(d.contains(r#"["note","say ""hi"""]"#), "{d}");
        assert!(to_sqf_pairs(br#"{"t":"rm_rf"}"#).is_err());
        assert!(to_sqf_pairs(b"nope").is_err());
    }

    #[test]
    fn loopback() {
        let voice_rx = UdpSocket::bind("127.0.0.1:0").unwrap();
        voice_rx.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        let (tx, rx) = mpsc::channel();
        let link = CasLink::start(0, voice_rx.local_addr().unwrap(), move |f, d| {
            let _ = tx.send((f, d));
        })
        .unwrap();
        let s = UdpSocket::bind("127.0.0.1:0").unwrap();
        s.send_to(br#"{"t":"cas_cmd","cmd":"cleared_hot"}"#, ("127.0.0.1", link.local_port)).unwrap();
        s.send_to(b"junk", ("127.0.0.1", link.local_port)).unwrap();
        let (f, d) = rx.recv_timeout(Duration::from_secs(2)).unwrap();
        assert_eq!(f, "cas_cmd");
        assert!(d.contains(r#"["cmd","cleared_hot"]"#) && d.contains(r#"["t","cas_cmd"]"#), "{d}");
        assert_eq!(link.send(r#"{"t":"cas_event","ev":"in","data":{}}"#), "ok");
        assert!(link.send(r#"{"t":"other"}"#).contains("cas_event"));
        let mut buf = [0u8; 512];
        let n = voice_rx.recv(&mut buf).unwrap();
        assert!(std::str::from_utf8(&buf[..n]).unwrap().contains("\"ev\":\"in\""));
        std::thread::sleep(Duration::from_millis(100));
        assert_eq!(link.stats_sqf(), "[2,1,1,1]");
    }
}
