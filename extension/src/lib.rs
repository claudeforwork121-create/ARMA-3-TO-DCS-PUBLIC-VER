//! DCS <-> Arma 3 bridge extension, Phase 1.
//!
//! SQF (server):
//!   "bridge" callExtension ["init", [<mission dir>, 49500, "127.0.0.1", 49501]]
//!        loads <mission dir>/bridge/transform.json and weapon_map.json, starts the UDP thread
//!   "bridge" callExtension ["send", [<json>]]   Arma -> DCS (x,y in Arma metres)
//!   "bridge" callExtension ["stats", []]        "[received,bad,stale,forwarded,sent,send_errors,fallback_weapons]"
//!   "bridge" callExtension ["unmapped", []]     DCS weapon names that used the fallback
//!   "bridge" callExtension ["stop", []]
//!
//! DCS messages arrive as ExtensionCallback events: name "bridge", function = message
//! type (jet, wshot, wpos, wimp, gun, hello, jetdead), data = SQF array (see
//! bridge_core::messages::to_sqf).

pub mod net;

use arma_rs::{arma, Context, Extension};
use bridge_core::{Transform, WeaponMap};
use std::net::ToSocketAddrs;
use std::path::Path;
use std::sync::Mutex;

static BRIDGE: Mutex<Option<net::Bridge>> = Mutex::new(None);

#[arma]
fn init() -> Extension {
    Extension::build()
        .command("version", version)
        .command("init", start)
        .command("send", send)
        .command("stats", stats)
        .command("unmapped", unmapped)
        .command("stop", stop)
        .finish()
}

fn version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

fn start(ctx: Context, dir: String, listen: u16, dcs_host: String, dcs_port: u16) -> String {
    let mut g = match BRIDGE.lock() {
        Ok(g) => g,
        Err(_) => return "error: lock poisoned".into(),
    };
    if g.is_some() {
        return "already running".into();
    }
    let base = Path::new(&dir).join("bridge");
    let tf = match Transform::load(base.join("transform.json")) {
        Ok(t) => t,
        Err(e) => return format!("error: transform.json: {e}"),
    };
    let wm = match WeaponMap::load(base.join("weapon_map.json")) {
        Ok(w) => w,
        Err(e) => return format!("error: {e}"),
    };
    let dcs = match (dcs_host.as_str(), dcs_port).to_socket_addrs().ok().and_then(|mut a| a.next()) {
        Some(a) => a,
        None => return format!("error: bad DCS address {dcs_host}:{dcs_port}"),
    };
    match net::Bridge::start(listen, dcs, tf, wm, move |f, d| {
        let _ = ctx.callback_data("bridge", f, d);
    }) {
        Ok(b) => {
            let port = b.local_port;
            *g = Some(b);
            format!("ok: listening on udp {port}, sending to {dcs}")
        }
        Err(e) => format!("error: {e}"),
    }
}

fn send(json: String) -> String {
    match BRIDGE.lock() {
        Ok(g) => g.as_ref().map(|b| b.send(&json)).unwrap_or_else(|| "error: not running".into()),
        Err(_) => "error: lock poisoned".into(),
    }
}

fn stats() -> String {
    match BRIDGE.lock() {
        Ok(g) => g.as_ref().map(|b| b.stats.sqf()).unwrap_or_else(|| "[]".into()),
        Err(_) => "[]".into(),
    }
}

fn unmapped() -> String {
    match BRIDGE.lock() {
        Ok(g) => g.as_ref().map(|b| b.unmapped().join(",")).unwrap_or_default(),
        Err(_) => String::new(),
    }
}

fn stop() -> String {
    match BRIDGE.lock() {
        Ok(mut g) => {
            if let Some(b) = g.take() {
                b.stop();
            }
            "stopped".into()
        }
        Err(_) => "error: lock poisoned".into(),
    }
}
