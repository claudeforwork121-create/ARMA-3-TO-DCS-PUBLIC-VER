//! The DLL's network side outside Arma, for dev/stack/test_stack.py: the same Bridge the DLL runs,
//! with Arma replaced by stdin/stdout.
//!
//!   stack_harness <listen port> <dcs host:port> <config dir>
//!
//! stdin, one per line:   send <json>        what bridge_fnc_send would pass ("bridge" callExtension ["send", ...])
//!                        stats | alive | quit
//! stdout, one per line:  DLV <function>\t<sqf data>     what Arma's ExtensionCallback would get
//!                        SENT <answer> | STATS <sqf> | READY <port>

use bridge::net::Bridge;
use bridge_core::{Transform, WeaponMap};
use std::io::{BufRead, Write};
use std::sync::{Arc, Mutex};

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let port: u16 = a[1].parse().expect("listen port");
    let dcs = a[2].parse().expect("dcs host:port");
    let dir = std::path::Path::new(&a[3]);
    let tf = Transform::from_json_str(&std::fs::read_to_string(dir.join("transform.json")).unwrap()).unwrap();
    let wm = WeaponMap::from_json_str(&std::fs::read_to_string(dir.join("weapon_map.json")).unwrap()).unwrap();
    let out = Arc::new(Mutex::new(std::io::stdout()));
    let o2 = out.clone();
    let b = Bridge::start(port, dcs, tf, wm, move |f, d| {
        let mut o = o2.lock().unwrap();
        let _ = writeln!(o, "DLV {f}\t{d}");
        let _ = o.flush();
    })
    .expect("start");
    {
        let mut o = out.lock().unwrap();
        let _ = writeln!(o, "READY {}", b.local_port);
        let _ = o.flush();
    }
    for line in std::io::stdin().lock().lines() {
        let line = match line {
            Ok(l) => l,
            Err(_) => break,
        };
        let reply = if let Some(j) = line.strip_prefix("send ") {
            format!("SENT {}", b.send(j))
        } else if line == "stats" {
            format!("STATS {}", b.stats.sqf())
        } else if line == "alive" {
            b.alive();
            "ALIVE".into()
        } else if line == "quit" {
            break;
        } else {
            format!("ERR unknown {line}")
        };
        let mut o = out.lock().unwrap();
        let _ = writeln!(o, "{reply}");
        let _ = o.flush();
    }
}
