//! Phase 0 / Test 6 spike: UDP listener inside an Arma 3 extension.
//!
//! SQF:
//!   "bridge" callExtension ["version", []]
//!   "bridge" callExtension ["start", [49500]]   -> starts the UDP thread
//!   "bridge" callExtension ["stats", []]        -> "[received,bad,forwarded]"
//!   "bridge" callExtension ["stop", []]
//!
//! Each `jet` datagram is turned into an SQF array string and pushed to the game
//! with an ExtensionCallback: name "bridge", function "jet",
//! data "[seq,x,y,agl,hdg,pitch,bank,[vx,vy,vz],age_ms]".
//! The game thread never waits on the network.

use arma_rs::{arma, Context, Extension};
use serde_json::Value;
use std::net::UdpSocket;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

static RUNNING: AtomicBool = AtomicBool::new(false);
static RECEIVED: AtomicU64 = AtomicU64::new(0);
static BAD: AtomicU64 = AtomicU64::new(0);
static FORWARDED: AtomicU64 = AtomicU64::new(0);

#[arma]
fn init() -> Extension {
    Extension::build()
        .command("version", version)
        .command("start", start)
        .command("stop", stop)
        .command("stats", stats)
        .finish()
}

fn version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

fn start(ctx: Context, port: u16) -> String {
    if RUNNING.swap(true, Ordering::SeqCst) {
        return "already running".to_string();
    }
    let sock = match UdpSocket::bind(("0.0.0.0", port)) {
        Ok(s) => s,
        Err(e) => {
            RUNNING.store(false, Ordering::SeqCst);
            return format!("bind error: {e}");
        }
    };
    // Short timeout so `stop` takes effect quickly.
    let _ = sock.set_read_timeout(Some(Duration::from_millis(200)));

    std::thread::spawn(move || {
        let mut buf = [0u8; 4096];
        while RUNNING.load(Ordering::SeqCst) {
            match sock.recv(&mut buf) {
                Ok(n) => {
                    RECEIVED.fetch_add(1, Ordering::Relaxed);
                    match to_sqf(&buf[..n]) {
                        Some((func, data)) => {
                            let _ = ctx.callback_data("bridge", func, data);
                            FORWARDED.fetch_add(1, Ordering::Relaxed);
                        }
                        None => {
                            BAD.fetch_add(1, Ordering::Relaxed);
                        }
                    }
                }
                Err(_) => continue, // timeout or transient error
            }
        }
    });
    format!("listening on udp {port}")
}

fn stop() -> String {
    RUNNING.store(false, Ordering::SeqCst);
    "stopping".to_string()
}

fn stats() -> String {
    format!(
        "[{},{},{}]",
        RECEIVED.load(Ordering::Relaxed),
        BAD.load(Ordering::Relaxed),
        FORWARDED.load(Ordering::Relaxed)
    )
}

fn now_secs() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

/// Turn one datagram into (callback function name, SQF array string).
fn to_sqf(bytes: &[u8]) -> Option<(&'static str, String)> {
    let v: Value = serde_json::from_slice(bytes).ok()?;
    match v.get("t")?.as_str()? {
        "jet" => {
            let f = |k: &str| v.get(k).and_then(Value::as_f64).unwrap_or(0.0);
            let vel = v.get("vel").and_then(Value::as_array);
            let vc = |i: usize| {
                vel.and_then(|a| a.get(i))
                    .and_then(Value::as_f64)
                    .unwrap_or(0.0)
            };
            let age_ms = (now_secs() - f("ts")) * 1000.0;
            Some((
                "jet",
                format!(
                    "[{},{:.2},{:.2},{:.2},{:.3},{:.3},{:.3},[{:.2},{:.2},{:.2}],{:.1}]",
                    v.get("seq").and_then(Value::as_u64).unwrap_or(0),
                    f("x"),
                    f("y"),
                    f("agl"),
                    f("hdg"),
                    f("pitch"),
                    f("bank"),
                    vc(0),
                    vc(1),
                    vc(2),
                    age_ms
                ),
            ))
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn jet_converts() {
        let msg = br#"{"t":"jet","seq":7,"ts":0,"x":1000.5,"y":2000,"agl":500,
            "hdg":90,"pitch":-5,"bank":30,"vel":[150,0,-10]}"#;
        let (func, data) = to_sqf(msg).unwrap();
        assert_eq!(func, "jet");
        assert!(data.starts_with("[7,1000.50,2000.00,500.00,90.000,-5.000,30.000,[150.00,0.00,-10.00],"));
    }

    #[test]
    fn junk_rejected() {
        assert!(to_sqf(b"not json").is_none());
        assert!(to_sqf(br#"{"t":"other"}"#).is_none());
    }
}
