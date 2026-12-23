//! The DLL's AI-pilot link outside Arma, for dev/stack/test_stack.py.
//!   cas_harness <listen port> <voice port>
//! stdin:  send <json> (an Arma event, as aicas_fnc_send passes it) | quit
//! stdout: DLV <function>\t<sqf pairs>  (what Arma's ExtensionCallback gets) | SENT <answer> | READY <port>

use bridge::cas::CasLink;
use std::io::{BufRead, Write};
use std::sync::{Arc, Mutex};

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let port: u16 = a[1].parse().expect("listen port");
    let voice = std::net::SocketAddr::from(([127, 0, 0, 1], a[2].parse::<u16>().expect("voice port")));
    let out = Arc::new(Mutex::new(std::io::stdout()));
    let o2 = out.clone();
    let c = CasLink::start(port, voice, move |f, d| {
        let mut o = o2.lock().unwrap();
        let _ = writeln!(o, "DLV {f}\t{d}");
        let _ = o.flush();
    })
    .expect("start");
    {
        let mut o = out.lock().unwrap();
        let _ = writeln!(o, "READY {}", c.local_port);
        let _ = o.flush();
    }
    for line in std::io::stdin().lock().lines().map_while(Result::ok) {
        let reply = match line.strip_prefix("send ") {
            Some(j) => format!("SENT {}", c.send(j)),
            None if line == "quit" => break,
            None => format!("ERR unknown {line}"),
        };
        let mut o = out.lock().unwrap();
        let _ = writeln!(o, "{reply}");
        let _ = o.flush();
    }
}
