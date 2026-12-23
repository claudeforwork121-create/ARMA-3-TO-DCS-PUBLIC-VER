//! Soak: the network loop at 10x the real rate for a while. Memory must stay flat and every
//! datagram must be counted somewhere.   cargo test --release --test soak -- --ignored --nocapture
//! SOAK_SECS sets the length (default 120).

use bridge::net::Bridge;
use bridge_core::{Transform, WeaponMap};
use std::net::UdpSocket;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

fn rss_kb() -> u64 {
    std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|s| s.lines().find(|l| l.starts_with("VmRSS:")).and_then(|l| l.split_whitespace().nth(1)?.parse().ok()))
        .unwrap_or(0)
}

#[test]
#[ignore]
fn ten_times_real_rate_for_minutes() {
    let secs: u64 = std::env::var("SOAK_SECS").ok().and_then(|s| s.parse().ok()).unwrap_or(120);
    let tf = Transform::from_json_str(include_str!("../../config/transform.json")).unwrap();
    let wm = WeaponMap::from_json_str(include_str!("../../config/weapon_map.json")).unwrap();
    let delivered = Arc::new(AtomicU64::new(0));
    let malformed = Arc::new(AtomicU64::new(0));
    let (d2, m2) = (delivered.clone(), malformed.clone());
    let b = Bridge::start(0, "127.0.0.1:9".parse().unwrap(), tf, wm, move |_f, d| {
        if !(d.starts_with('[') && d.ends_with(']')) {
            m2.fetch_add(1, Ordering::Relaxed);
        }
        d2.fetch_add(1, Ordering::Relaxed);
    })
    .unwrap();
    let to = ("127.0.0.1", b.local_port);
    let tx = UdpSocket::bind("127.0.0.1:0").unwrap();
    let t0 = Instant::now();
    let (mut sent, mut seq, mut wseq) = (0u64, 0u64, 0u64);
    let mut rss: Vec<u64> = Vec::new();
    let mut next_sample = Duration::from_secs(10);
    while t0.elapsed() < Duration::from_secs(secs) {
        let ts = t0.elapsed().as_secs_f64();
        // about 300 jet updates and 30 weapon messages a second (real: 30 and a few), plus junk
        for _ in 0..10 {
            seq += 1;
            let j = format!(r#"{{"t":"jet","seq":{seq},"ts":{ts:.3},"lat":41.98,"lon":44.11,"agl":900,"hdg":0.5,"pitch":0,"bank":0.1,"vel":[0,150,0]}}"#);
            tx.send_to(j.as_bytes(), to).unwrap();
            sent += 1;
        }
        wseq += 1;
        let w = format!(r#"{{"t":"wpos","seq":{wseq},"ts":{ts:.3},"id":{},"lat":41.98,"lon":44.11,"agl":400,"vel":[1,2,3]}}"#, wseq % 50);
        tx.send_to(w.as_bytes(), to).unwrap();
        sent += 1;
        if wseq % 100 == 0 {
            tx.send_to(b"junk", to).unwrap();
            sent += 1;
        }
        b.alive();
        std::thread::sleep(Duration::from_micros(3000));
        if t0.elapsed() >= next_sample {
            next_sample += Duration::from_secs(10);
            rss.push(rss_kb());
            println!(
                "{:>4} s  sent {sent}  stats {}  delivered {}  rss {} KB",
                t0.elapsed().as_secs(),
                b.stats.sqf(),
                delivered.load(Ordering::Relaxed),
                rss.last().unwrap()
            );
        }
    }
    std::thread::sleep(Duration::from_millis(500));
    let st: Vec<u64> = b.stats.sqf().trim_matches(['[', ']']).split(',').map(|x| x.parse().unwrap()).collect();
    let (received, bad, stale, forwarded, held, unheard) = (st[0], st[1], st[2], st[3], st[7], st[8]);
    println!("final: sent {sent} received {received} bad {bad} stale {stale} forwarded {forwarded} held {held} unheard {unheard}");
    // every datagram that arrived is in exactly one bucket
    assert_eq!(received, bad + stale + forwarded + held + unheard, "{st:?}");
    assert_eq!(forwarded, delivered.load(Ordering::Relaxed));
    assert_eq!(malformed.load(Ordering::Relaxed), 0);
    // local UDP can drop a few under load, but not many
    assert!(received as f64 > sent as f64 * 0.98, "lost {} of {sent}", sent - received);
    // memory flat: the last sample within 2 MB of the second (the first includes warm-up)
    if rss.len() >= 3 {
        assert!(rss[rss.len() - 1] < rss[1] + 2048, "memory grew: {rss:?}");
    }
}
