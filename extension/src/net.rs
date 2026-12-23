//! Network side of the extension, independent of Arma so it can be tested.

use bridge_core::{arma_to_wire, to_sqf, Crew, DcsMsg, SeqTracker, Transform, WeaponMap, Verdict};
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
    /// updates from the second seat that were held back (multicrew)
    pub held: AtomicU64,
    /// messages not passed to Arma because its scripts stopped calling "alive" (loading screen,
    /// menu, long stall): queued, they would replay as a burst of old data afterwards
    pub unheard: AtomicU64,
}

impl Stats {
    pub fn sqf(&self) -> String {
        let l = |a: &AtomicU64| a.load(Ordering::Relaxed);
        format!(
            "[{},{},{},{},{},{},{},{},{}]",
            l(&self.received), l(&self.bad), l(&self.stale), l(&self.forwarded), l(&self.sent), l(&self.send_errors), l(&self.fallback_weapons), l(&self.held), l(&self.unheard)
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
    /// ms since t0 of Arma's last "alive"; 0 = never called (older scripts: always deliver)
    alive_ms: Arc<AtomicU64>,
    /// UNHEARD_AFTER_MS, shorter in tests
    pub unheard_after_ms: Arc<AtomicU64>,
    thread: Option<std::thread::JoinHandle<()>>,
}

/// How long Arma may go without calling "alive" before messages stop being queued for it.
pub const UNHEARD_AFTER_MS: u64 = 5000;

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
        let alive_ms = Arc::new(AtomicU64::new(0));
        let unheard_after_ms = Arc::new(AtomicU64::new(UNHEARD_AFTER_MS));
        let t0 = Instant::now();
        let thread;
        {
            let (running, stats, tf, warned, alive_ms, unheard_after) = (running.clone(), stats.clone(), tf.clone(), warned.clone(), alive_ms.clone(), unheard_after_ms.clone());
            thread = std::thread::spawn(move || {
                // the largest UDP datagram: a smaller buffer cuts long messages off (an error on Windows)
                let mut buf = vec![0u8; 65536];
                // one tracker per DCS script: Export.lua (jet, hello) and the mission script
                // (weapons) count seq separately, so a shared tracker dropped weapon messages
                // whenever the jet's count was less than 1000 ahead of the weapons'
                // Export.lua's stream may come from two seats (multicrew): one tracker per sender
                // and one leading seat, see bridge_core::crew
                let mut mission_seq = SeqTracker::default();
                let mut crew = Crew::default();
                let clock = Instant::now();
                while running.load(Ordering::SeqCst) {
                    let (n, from) = match sock.recv_from(&mut buf) {
                        Ok(r) => r,
                        // the 200 ms timeout that lets the loop see `running`
                        Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => continue,
                        // anything else (a datagram cut short, a reset): counted, so it shows in stats / DLL_BAD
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
                    let msg = if msg.stream() == 0 {
                        match crew.admit(from, clock.elapsed().as_secs_f64(), msg) {
                            Verdict::Forward(m) => m,
                            Verdict::Stale => {
                                stats.stale.fetch_add(1, Ordering::Relaxed);
                                continue;
                            }
                            Verdict::Held => {
                                stats.held.fetch_add(1, Ordering::Relaxed);
                                continue;
                            }
                        }
                    } else {
                        if !mission_seq.accept_ts(msg.seq(), msg.ts()) {
                            stats.stale.fetch_add(1, Ordering::Relaxed);
                            continue;
                        }
                        msg
                    };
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
                    // Arma's scripts said they were alive, then stopped: don't pile messages up for them
                    let last = alive_ms.load(Ordering::Relaxed);
                    if last != 0 && (t0.elapsed().as_millis() as u64).saturating_sub(last) > unheard_after.load(Ordering::Relaxed) {
                        stats.unheard.fetch_add(1, Ordering::Relaxed);
                        continue;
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
        Ok(Self { stats, running, out, dcs, tf, seq: AtomicU64::new(0), t0, local_port, warned, alive_ms, unheard_after_ms, thread: Some(thread) })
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

    /// Arma's scripts are running and reading what we send (called about once a second).
    pub fn alive(&self) {
        self.alive_ms.store((self.t0.elapsed().as_millis() as u64).max(1), Ordering::Relaxed);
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
        assert!(d.contains("\"Bo_Mk82\"") && d.ends_with(",true,0.00,[0.00,0.00,0.00]]"), "{d}");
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
        assert_eq!(b.stats.sqf(), "[4,1,1,2,2,1,1,0,0]");
        b.stop();
    }

    fn jet(seq: u64) -> String {
        format!(r#"{{"t":"jet","seq":{seq},"ts":{seq},"lat":41.98,"lon":44.11,"agl":900,"hdg":0,"pitch":0,"bank":0}}"#)
    }

    #[test]
    fn nothing_piles_up_while_arma_is_not_listening() {
        let (txc, rxc) = mpsc::channel();
        let b = Bridge::start(0, "127.0.0.1:9".parse().unwrap(), tf(), wm(), move |f, _d| {
            let _ = txc.send(f);
        })
        .unwrap();
        let to = ("127.0.0.1", b.local_port);
        let tx = UdpSocket::bind("127.0.0.1:0").unwrap();
        // older scripts never call alive: everything is delivered
        tx.send_to(jet(1).as_bytes(), to).unwrap();
        assert_eq!(rxc.recv_timeout(Duration::from_secs(2)).unwrap(), "jet");
        // scripts that call alive, then stop (loading screen): dropped and counted, not queued
        b.unheard_after_ms.store(50, Ordering::Relaxed);
        b.alive();
        std::thread::sleep(Duration::from_millis(150));
        for s in 2..6 {
            tx.send_to(jet(s).as_bytes(), to).unwrap();
        }
        std::thread::sleep(Duration::from_millis(150));
        assert!(rxc.try_recv().is_err(), "messages were queued for an Arma that wasn't listening");
        assert!(b.stats.sqf().ends_with(",4]"), "{}", b.stats.sqf());
        // alive again: delivered again
        b.alive();
        tx.send_to(jet(7).as_bytes(), to).unwrap();
        assert_eq!(rxc.recv_timeout(Duration::from_secs(2)).unwrap(), "jet");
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
