//! Network side of the extension, independent of Arma so it can be tested.

use bridge_core::{arma_to_wire, to_sqf, DcsMsg, SeqTracker, Transform, WeaponMap};
use std::net::{SocketAddr, UdpSocket};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

#[derive(Default)]
pub struct Stats {
    pub received: AtomicU64,
    pub bad: AtomicU64,
    pub stale: AtomicU64,
    pub forwarded: AtomicU64,
    pub sent: AtomicU64,
    pub send_errors: AtomicU64,
    pub fallback_weapons: AtomicU64,
}

impl Stats {
    pub fn sqf(&self) -> String {
        let l = |a: &AtomicU64| a.load(Ordering::Relaxed);
        format!(
            "[{},{},{},{},{},{},{}]",
            l(&self.received), l(&self.bad), l(&self.stale), l(&self.forwarded), l(&self.sent), l(&self.send_errors), l(&self.fallback_weapons)
        )
    }
}

pub struct Bridge {
    pub stats: Arc<Stats>,
    running: Arc<AtomicBool>,
    out: UdpSocket,
    dcs: SocketAddr,
    tf: Arc<Transform>,
    seq: AtomicU64,
    t0: Instant,
    pub local_port: u16,
    warned: Arc<Mutex<Vec<String>>>,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl Bridge {
    /// Bind `listen_port` (0 = any) for DCS -> Arma and start the receive thread.
    /// `deliver(function, data)` is called on that thread for each good message.
    pub fn start<F>(listen_port: u16, dcs: SocketAddr, tf: Transform, wm: WeaponMap, deliver: F) -> std::io::Result<Self>
    where
        F: Fn(&'static str, String) + Send + 'static,
    {
        let sock = UdpSocket::bind(("0.0.0.0", listen_port))?;
        sock.set_read_timeout(Some(Duration::from_millis(200)))?;
        let local_port = sock.local_addr()?.port();
        let out = UdpSocket::bind(("0.0.0.0", 0))?;
        let running = Arc::new(AtomicBool::new(true));
        let stats = Arc::new(Stats::default());
        let tf = Arc::new(tf);
        let warned = Arc::new(Mutex::new(Vec::new()));
        let thread;
        {
            let (running, stats, tf, warned) = (running.clone(), stats.clone(), tf.clone(), warned.clone());
            thread = std::thread::spawn(move || {
                // the largest UDP datagram: a smaller buffer cuts long messages off (an error on Windows)
                let mut buf = vec![0u8; 65536];
                // one tracker per DCS script: Export.lua (jet, hello) and the mission script
                // (weapons) count seq separately, so a shared tracker dropped weapon messages
                // whenever the jet's count was less than 1000 ahead of the weapons'
                let mut seq = [SeqTracker::default(), SeqTracker::default()];
                while running.load(Ordering::SeqCst) {
                    let n = match sock.recv(&mut buf) {
                        Ok(n) => n,
                        // the 200 ms timeout that lets the loop see `running`
                        Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => continue,
                        // anything else (a datagram cut short, a reset): counted, so it shows in stats
                        Err(_) => {
                            stats.received.fetch_add(1, Ordering::Relaxed);
                            stats.bad.fetch_add(1, Ordering::Relaxed);
                            continue;
                        }
                    };
                    stats.received.fetch_add(1, Ordering::Relaxed);
                    let msg = match DcsMsg::parse(&buf[..n]) {
                        Ok(m) => m,
                        Err(_) => {
                            stats.bad.fetch_add(1, Ordering::Relaxed);
                            continue;
                        }
                    };
                    if !seq[msg.stream()].accept_ts(msg.seq(), msg.ts()) {
                        stats.stale.fetch_add(1, Ordering::Relaxed);
                        continue;
                    }
                    if let DcsMsg::Wimp { wtype, .. } | DcsMsg::Gun { wtype, .. } = &msg {
                        if wm.lookup(wtype).fallback {
                            stats.fallback_weapons.fetch_add(1, Ordering::Relaxed);
                            if let Ok(mut w) = warned.lock() {
                                if !w.contains(wtype) {
                                    w.push(wtype.clone());
                                }
                            }
                        }
                    }
                    // a panic here would end this thread and the bridge would go quiet: count it and go on
                    let done = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                        let (f, d) = to_sqf(&msg, &tf, &wm);
                        deliver(f, d);
                    }));
                    if done.is_ok() {
                        stats.forwarded.fetch_add(1, Ordering::Relaxed);
                    } else {
                        stats.bad.fetch_add(1, Ordering::Relaxed);
                    }
                }
            });
        }
        Ok(Self { stats, running, out, dcs, tf, seq: AtomicU64::new(0), t0: Instant::now(), local_port, warned, thread: Some(thread) })
    }

    /// Arma -> DCS: validate, convert, send. Returns "ok" or the error text.
    pub fn send(&self, json: &str) -> String {
        let seq = self.seq.fetch_add(1, Ordering::Relaxed) + 1;
        match arma_to_wire(json, &self.tf, seq, self.t0.elapsed().as_secs_f64()) {
            Ok(wire) => match self.out.send_to(wire.as_bytes(), self.dcs) {
                Ok(_) => {
                    self.stats.sent.fetch_add(1, Ordering::Relaxed);
                    "ok".into()
                }
                Err(e) => {
                    self.stats.send_errors.fetch_add(1, Ordering::Relaxed);
                    format!("send error: {e}")
                }
            },
            Err(e) => {
                self.stats.send_errors.fetch_add(1, Ordering::Relaxed);
                e
            }
        }
    }

    /// DCS weapon names that hit the fallback so far (fill these into weapon_map.json).
    pub fn unmapped(&self) -> Vec<String> {
        self.warned.lock().map(|w| w.clone()).unwrap_or_default()
    }

    pub fn stop(&self) {
        self.running.store(false, Ordering::SeqCst);
    }
}

impl Drop for Bridge {
    /// Stops the thread and waits for it (at most one 200 ms receive timeout), so the port is
    /// free again for the next mission's "init".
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

    fn tf() -> Transform {
        Transform::from_json_str(include_str!("../../config/transform.json")).unwrap()
    }
    fn wm() -> WeaponMap {
        WeaponMap::from_json_str(include_str!("../../config/weapon_map.json")).unwrap()
    }

    #[test]
    fn a_new_mission_can_start_on_the_same_port_at_once() {
        let first = Bridge::start(0, "127.0.0.1:9".parse().unwrap(), tf(), wm(), |_, _| {}).unwrap();
        let port = first.local_port;
        drop(first); // what "init" does for the next mission: waits for the thread, frees the port
        let second = Bridge::start(port, "127.0.0.1:9".parse().unwrap(), tf(), wm(), |_, _| {});
        assert!(second.is_ok(), "port {port} still held: {:?}", second.err());
    }

    #[test]
    fn loopback_both_ways() {
        let dcs_rx = UdpSocket::bind("127.0.0.1:0").unwrap();
        dcs_rx.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        let (txc, rxc) = mpsc::channel::<(String, String)>();
        let b = Bridge::start(0, dcs_rx.local_addr().unwrap(), tf(), wm(), move |f, d| {
            let _ = txc.send((f.to_string(), d));
        })
        .unwrap();

        // DCS -> Arma
        let dcs_tx = UdpSocket::bind("127.0.0.1:0").unwrap();
        let to = ("127.0.0.1", b.local_port);
        dcs_tx.send_to(br#"{"t":"jet","seq":1,"ts":1,"lat":41.984185,"lon":44.113938,"agl":900,"hdg":0,"pitch":0,"bank":0}"#, to).unwrap();
        dcs_tx.send_to(br#"{"t":"jet","seq":1,"ts":1,"lat":41.98,"lon":44.11,"agl":900,"hdg":0,"pitch":0,"bank":0}"#, to).unwrap(); // stale
        dcs_tx.send_to(b"garbage", to).unwrap();
        dcs_tx.send_to(br#"{"t":"wimp","seq":2,"ts":9,"id":4,"type":"MYSTERY_BOMB","lat":41.98,"lon":44.11}"#, to).unwrap();
        let (f, d) = rxc.recv_timeout(Duration::from_secs(2)).unwrap();
        assert_eq!(f, "jet");
        let x: f64 = d.split(',').nth(1).unwrap().parse().unwrap();
        assert!(d.starts_with("[1,") && (x - 8000.0).abs() < 1.0, "{d}");
        let (f, d) = rxc.recv_timeout(Duration::from_secs(2)).unwrap();
        assert_eq!(f, "wimp");
        assert!(d.contains("\"Bo_Mk82\"") && d.ends_with("true]"), "{d}");
        assert_eq!(b.unmapped(), vec!["MYSTERY_BOMB".to_string()]);

        // Arma -> DCS
        assert_eq!(b.send(r#"{"t":"laser","id":"SABER 11","x":8000,"y":8000,"code":1688}"#), "ok");
        let mut buf = [0u8; 2048];
        let n = dcs_rx.recv(&mut buf).unwrap();
        let v: serde_json::Value = serde_json::from_slice(&buf[..n]).unwrap();
        assert_eq!(v["t"], "laser");
        assert!((v["lon"].as_f64().unwrap() - 44.113938).abs() < 1e-4);
        // a code DCS can't use still goes through: bridge_ms.lua falls back to 1688 and warns the pilot
        assert_eq!(b.send(r#"{"t":"laser","id":"SABER 11","x":8000,"y":8000,"code":1111}"#), "ok");
        assert!(dcs_rx.recv(&mut buf).is_ok());
        assert!(b.send(r#"{"t":"laser","x":1,"y":1}"#).contains("code"));

        std::thread::sleep(Duration::from_millis(100));
        assert_eq!(b.stats.sqf(), "[4,1,1,2,2,1,1]");
        b.stop();
    }

    #[test]
    fn weapons_not_dropped_behind_the_jet_stream() {
        // Export.lua has sent 500 jet updates (seq 500); the mission script's first weapon is seq 1.
        let dcs_rx = UdpSocket::bind("127.0.0.1:0").unwrap();
        let (txc, rxc) = mpsc::channel::<(String, String)>();
        let b = Bridge::start(0, dcs_rx.local_addr().unwrap(), tf(), wm(), move |f, d| {
            let _ = txc.send((f.to_string(), d));
        })
        .unwrap();
        let tx = UdpSocket::bind("127.0.0.1:0").unwrap();
        let to = ("127.0.0.1", b.local_port);
        tx.send_to(br#"{"t":"jet","seq":500,"ts":17,"lat":41.98,"lon":44.11,"agl":900,"hdg":0,"pitch":0,"bank":0}"#, to).unwrap();
        tx.send_to(br#"{"t":"wshot","seq":1,"ts":17,"id":9,"type":"GBU_12","lat":41.98,"lon":44.11,"agl":900}"#, to).unwrap();
        tx.send_to(br#"{"t":"jet","seq":501,"ts":17,"lat":41.98,"lon":44.11,"agl":900,"hdg":0,"pitch":0,"bank":0}"#, to).unwrap();
        tx.send_to(br#"{"t":"wimp","seq":2,"ts":40,"id":9,"type":"GBU_12","lat":41.98,"lon":44.11}"#, to).unwrap();
        tx.send_to(br#"{"t":"wimp","seq":2,"ts":40,"id":9,"type":"GBU_12","lat":41.98,"lon":44.11}"#, to).unwrap(); // real duplicate
        let got: Vec<String> = (0..4).map(|_| rxc.recv_timeout(Duration::from_secs(2)).unwrap().0).collect();
        assert_eq!(got, ["jet", "wshot", "jet", "wimp"]);
        std::thread::sleep(Duration::from_millis(100));
        assert_eq!(b.stats.stale.load(Ordering::Relaxed), 1);
        b.stop();
    }
}
