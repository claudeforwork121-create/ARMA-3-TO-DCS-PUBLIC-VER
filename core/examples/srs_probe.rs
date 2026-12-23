//! Radio step R1 check against a real SRS server.
//!
//!   cargo run --example srs_probe -- <host[:port]> <name> <freq MHz> [AM|FM] [eam-password]
//!
//! Joins as a blue client with one radio on that frequency, waits for the voice path, and
//! prints who else is on the server and every voice packet heard (size, frequency, sender).
//! It never transmits audio. Done when it shows in the SRS server's client list and the DCS
//! pilot keying on that frequency appears here.

use bridge_core::srs::*;
use std::time::{Duration, Instant};

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 4 {
        eprintln!("usage: srs_probe <host[:port]> <name> <freq MHz> [AM|FM] [eam-password]");
        std::process::exit(2);
    }
    let host = if a[1].contains(':') { a[1].clone() } else { format!("{}:{}", a[1], DEFAULT_PORT) };
    let mhz: f64 = a[3].parse().expect("frequency in MHz, e.g. 40.4");
    let m = match a.get(4).map(|s| s.to_uppercase()).as_deref() {
        Some("AM") => modulation::AM,
        _ => modulation::FM,
    };
    let radio = Radio::tuned("PRC-152", "probe", mhz * 1e6, m);
    let info = SrsClientInfo::new(&new_guid(), &a[2], coalition::BLUE, RadioInfo::with_radios("Arma", 0, &[radio]));
    let c = SrsClient::connect(host.as_str(), info, a.get(5).map(|s| s.as_str())).expect("connect");
    println!("connected as {} ({}), listening on {mhz} MHz", a[2], c.guid);
    let t0 = Instant::now();
    loop {
        match c.events.recv_timeout(Duration::from_secs(1)) {
            Ok(Event::VoiceReady) => println!("[{:>6.1}s] voice path ready", t0.elapsed().as_secs_f64()),
            Ok(Event::Control(e)) => {
                let who: Vec<String> = e.clients.unwrap_or_default().iter().map(|c| format!("{} ({})", c.name, c.coalition)).collect();
                let one = e.client.map(|c| c.name).unwrap_or_default();
                println!("[{:>6.1}s] control {} {} {}", t0.elapsed().as_secs_f64(), e.msg_type, one, who.join(", "));
            }
            Ok(Event::Voice(p)) => println!(
                "[{:>6.1}s] voice #{} {} bytes on {:.3} MHz from {}",
                t0.elapsed().as_secs_f64(),
                p.packet_number,
                p.audio.len(),
                p.freqs.first().map(|f| f.freq / 1e6).unwrap_or(0.0),
                p.tx_guid
            ),
            Ok(Event::Disconnected) => {
                println!("server closed the connection");
                break;
            }
            Err(_) => {
                let _ = c.keepalive();
            }
        }
    }
}
