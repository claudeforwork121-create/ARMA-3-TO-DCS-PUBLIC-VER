//! DCS <-> Arma 3 bridge extension, Phase 1.
//!
//! SQF (server):
//!   "bridge" callExtension ["init", [<mission dir>, 49500, "127.0.0.1", 49501]]
//!        loads <mission dir>/bridge/transform.json and weapon_map.json, starts the UDP thread
//!        (called again for a new mission: the old link is stopped and started fresh)
//!   "bridge" callExtension ["send", [<json>]]   Arma -> DCS (x,y in Arma metres)
//!   "bridge" callExtension ["stats", []]        "[received,bad,stale,forwarded,sent,send_errors,fallback_weapons,held,unheard]"
//!   "bridge" callExtension ["alive", []]        about once a second; 5 s without it and messages stop queueing for Arma
//!   "bridge" callExtension ["unmapped", []]     DCS weapon names that used the fallback
//!   "bridge" callExtension ["stop", []]
//!
//! AI CAS / ISR link (cas.rs; works without DCS):
//!   "bridge" callExtension ["cas_start", [49510, 49511]]   listen for the voice service, events go to 49511
//!   "bridge" callExtension ["cas_send", [<json>]]          {"t":"cas_event",...} or {"t":"isr_event",...}
//!   "bridge" callExtension ["cas_stats", []]               "[received,bad,sent,send_errors]"
//!   "bridge" callExtension ["cas_stop", []]
//! Voice messages arrive as ExtensionCallback events: name "cas", function = cas_task |
//! cas_cmd | isr_task, data = SQF array of [key, value] pairs (nested keys joined with '.').
//!
//! DCS messages arrive as ExtensionCallback events: name "bridge", function = message
//! type (jet, wshot, wpos, wimp, gun, hello, jetdead, cm, mission, bldg), data = SQF array (see
//! bridge_core::messages::to_sqf).

pub mod cas;
pub mod net;
pub mod rover;

use arma_rs::{arma, Context, Extension};
use bridge_core::{Transform, WeaponMap};
use std::net::ToSocketAddrs;
use std::path::Path;
use std::sync::Mutex;

static BRIDGE: Mutex<Option<net::Bridge>> = Mutex::new(None);
/// optional ROVER feed (rover.json next to transform.json): the DCS pod picture for Arma screens
static ROVER: Mutex<Option<rover::Rover>> = Mutex::new(None);
static CAS: Mutex<Option<cas::CasLink>> = Mutex::new(None);

/// A panic must never reach Arma: across the extension's C entry point it aborts the game.
/// Each command runs inside this, so a bug becomes an "error: ..." answer the SQF logs.
fn guarded(what: &str, f: impl FnOnce() -> String) -> String {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(s) => s,
        Err(e) => {
            let why = e.downcast_ref::<&str>().map(|s| s.to_string()).or_else(|| e.downcast_ref::<String>().cloned()).unwrap_or_default();
            format!("error: internal fault in {what} ({why}); please send the RPT")
        }
    }
}

#[arma]
fn init() -> Extension {
    Extension::build()
        .command("version", version)
        .command("init", start)
        .command("send", send)
        .command("stats", stats)
        .command("alive", alive)
        .command("unmapped", unmapped)
        .command("stop", stop)
        .command("rover_stats", rover_stats)
        .command("cas_start", cas_start)
        .command("cas_send", cas_send)
        .command("cas_stats", cas_stats)
        .command("cas_stop", cas_stop)
        .finish()
}

fn version() -> String {
    guarded("version", version_inner)
}

fn version_inner() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

fn start(ctx: Context, dir: String, listen: u16, dcs_host: String, dcs_port: u16) -> String {
    guarded("start", move || start_inner(ctx, dir, listen, dcs_host, dcs_port))
}

fn start_inner(ctx: Context, dir: String, listen: u16, dcs_host: String, dcs_port: u16) -> String {
    let mut g = match BRIDGE.lock() {
        Ok(g) => g,
        Err(_) => return "error: lock poisoned".into(),
    };
    // a new mission in the same Arma session: drop the old link (waits for its thread, frees
    // the port) and start again, so this mission's transform.json and weapon_map.json are used
    let restarted = g.take().is_some();
    let base = config_dir(&dir);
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
    // optional TAK feed: tak.json next to transform.json; a broken file is reported, not fatal
    let tak_path = base.join("tak.json");
    let (tak, tak_note) = match std::fs::read_to_string(&tak_path) {
        Err(_) => (None, String::new()),
        Ok(txt) => match bridge_core::cot::TakConfig::parse(&txt).and_then(|c| bridge_core::cot::CotSender::new(c).map_err(|e| e.to_string())) {
            Ok(c) => {
                let n = format!(", TAK feed to {}", c.cfg.target);
                (Some(c), n)
            }
            Err(e) => (None, format!(", TAK feed off ({e})")),
        },
    };
    // one Arma context, shared by the bridge and the ROVER feed callbacks
    let ctx = std::sync::Arc::new(std::sync::Mutex::new(ctx));
    // optional ROVER feed: rover.json next to transform.json; stopped and restarted with the bridge
    let rover_note = {
        let mut r = ROVER.lock().unwrap_or_else(|e| e.into_inner());
        r.take(); // frees the port before binding again
        match std::fs::read_to_string(base.join("rover.json")) {
            Err(_) => String::new(),
            Ok(txt) => match rover::RoverConfig::parse(&txt) {
                Err(e) => format!(", ROVER off ({e})"),
                Ok(cfg) => {
                    let rctx = ctx.clone();
                    match rover::Rover::start(cfg, move |f, d| {
                        if let Ok(c) = rctx.lock() {
                            let _ = c.callback_data("bridge", f, d);
                        }
                    }) {
                        Ok(rv) => {
                            let n = format!(", ROVER feed on tcp {}", rv.port);
                            *r = Some(rv);
                            n
                        }
                        Err(e) => format!(", ROVER off ({e})"),
                    }
                }
            },
        }
    };
    match net::Bridge::start(listen, dcs, tf, wm, move |f, d| {
        if let Ok(c) = ctx.lock() {
            let _ = c.callback_data("bridge", f, d);
        }
    }) {
        Ok(b) => {
            let port = b.local_port;
            b.set_cot(tak);
            *g = Some(b);
            format!("ok: listening on udp {port}, sending to {dcs}{tak_note}{rover_note}{}", if restarted { " (restarted for this mission)" } else { "" })
        }
        Err(e) => format!("error: {e}"),
    }
}

fn send(json: String) -> String {
    guarded("send", move || send_inner(json))
}

fn send_inner(json: String) -> String {
    match BRIDGE.lock() {
        Ok(g) => g.as_ref().map(|b| b.send(&json)).unwrap_or_else(|| "error: not running".into()),
        Err(_) => "error: lock poisoned".into(),
    }
}

/// Arma's scripts call this about once a second; after 5 s without it the DLL stops queueing
/// messages for Arma (loading screen, menu, long stall) and counts them in stats as "unheard".
fn alive() -> String {
    guarded("alive", alive_inner)
}

fn alive_inner() -> String {
    match BRIDGE.lock() {
        Ok(g) => match g.as_ref() {
            Some(b) => {
                b.alive();
                "ok".into()
            }
            None => "error: not running".into(),
        },
        Err(_) => "error: lock poisoned".into(),
    }
}

fn stats() -> String {
    guarded("stats", stats_inner)
}

fn stats_inner() -> String {
    match BRIDGE.lock() {
        Ok(g) => g.as_ref().map(|b| b.stats.sqf()).unwrap_or_else(|| "[]".into()),
        Err(_) => "[]".into(),
    }
}

fn unmapped() -> String {
    guarded("unmapped", unmapped_inner)
}

fn unmapped_inner() -> String {
    match BRIDGE.lock() {
        Ok(g) => g.as_ref().map(|b| b.unmapped().join(",")).unwrap_or_default(),
        Err(_) => String::new(),
    }
}

fn stop() -> String {
    guarded("stop", stop_inner)
}

fn stop_inner() -> String {
    match BRIDGE.lock() {
        Ok(mut g) => {
            if let Some(b) = g.take() {
                b.stop();
            }
            ROVER.lock().unwrap_or_else(|e| e.into_inner()).take();
            "stopped".into()
        }
        Err(_) => "error: lock poisoned".into(),
    }
}

/// [frames in from the pilot's PC, frames passed to Arma, bad connections], or [] when off
fn rover_stats() -> String {
    guarded("rover_stats", rover_stats_inner)
}

fn rover_stats_inner() -> String {
    use std::sync::atomic::Ordering::Relaxed;
    match ROVER.lock() {
        Ok(g) => g
            .as_ref()
            .map(|r| format!("[{},{},{}]", r.stats.frames_in.load(Relaxed), r.stats.frames_out.load(Relaxed), r.stats.bad.load(Relaxed)))
            .unwrap_or_else(|| "[]".into()),
        Err(_) => "[]".into(),
    }
}

fn cas_start(ctx: Context, listen: u16, voice_port: u16) -> String {
    guarded("cas_start", move || cas_start_inner(ctx, listen, voice_port))
}

fn cas_start_inner(ctx: Context, listen: u16, voice_port: u16) -> String {
    let mut g = match CAS.lock() {
        Ok(g) => g,
        Err(_) => return "error: lock poisoned".into(),
    };
    let restarted = g.take().is_some();   // new mission: start again, see start_inner
    let voice = std::net::SocketAddr::from(([127, 0, 0, 1], voice_port));
    match cas::CasLink::start(listen, voice, move |f, d| {
        let _ = ctx.callback_data("cas", &f, d);
    }) {
        Ok(l) => {
            let port = l.local_port;
            *g = Some(l);
            format!("ok: AI CAS link on udp {port}, events to {voice}{}", if restarted { " (restarted for this mission)" } else { "" })
        }
        Err(e) => format!("error: {e} (is another Arma or a test already using udp {listen}?)"),
    }
}

fn cas_send(json: String) -> String {
    guarded("cas_send", move || cas_send_inner(json))
}

fn cas_send_inner(json: String) -> String {
    match CAS.lock() {
        Ok(g) => g.as_ref().map(|l| l.send(&json)).unwrap_or_else(|| "error: not running".into()),
        Err(_) => "error: lock poisoned".into(),
    }
}

fn cas_stats() -> String {
    guarded("cas_stats", cas_stats_inner)
}

fn cas_stats_inner() -> String {
    match CAS.lock() {
        Ok(g) => g.as_ref().map(|l| l.stats_sqf()).unwrap_or_else(|| "[]".into()),
        Err(_) => "[]".into(),
    }
}

fn cas_stop() -> String {
    guarded("cas_stop", cas_stop_inner)
}

fn cas_stop_inner() -> String {
    match CAS.lock() {
        Ok(mut g) => {
            if let Some(l) = g.take() {
                l.stop();
            }
            "stopped".into()
        }
        Err(_) => "error: lock poisoned".into(),
    }
}

/// Where transform.json and weapon_map.json live: the mission's bridge\ folder (Eden test
/// missions), else %LOCALAPPDATA%\LongHaul\config (put there by install\install.ps1, used when
/// the bridge runs from the @long_haul mod, e.g. inside Antistasi), else <game dir>\@bridge\config.
fn config_dir(mission_dir: &str) -> std::path::PathBuf {
    let mut c = vec![Path::new(mission_dir).join("bridge")];
    if let Ok(l) = std::env::var("LOCALAPPDATA") {
        c.push(Path::new(&l).join("LongHaul").join("config"));
    }
    c.push(Path::new("@bridge").join("config"));
    c.iter().find(|p| p.join("transform.json").is_file()).cloned().unwrap_or_else(|| c[0].clone())
}

#[cfg(test)]
mod config_tests {
    #[test]
    fn mission_folder_wins_then_localappdata() {
        let t = std::env::temp_dir().join(format!("lh_cfg_{}", std::process::id()));
        let mission = t.join("mission");
        let local = t.join("local");
        std::fs::create_dir_all(mission.join("bridge")).unwrap();
        std::fs::create_dir_all(local.join("LongHaul").join("config")).unwrap();
        std::fs::write(local.join("LongHaul").join("config").join("transform.json"), "{}").unwrap();
        std::env::set_var("LOCALAPPDATA", &local);
        assert_eq!(super::config_dir(mission.to_str().unwrap()), local.join("LongHaul").join("config"));
        std::fs::write(mission.join("bridge").join("transform.json"), "{}").unwrap();
        assert_eq!(super::config_dir(mission.to_str().unwrap()), mission.join("bridge"));
        let _ = std::fs::remove_dir_all(&t);
    }
}

#[cfg(test)]
mod guard_tests {
    #[test]
    fn a_panic_becomes_an_error_answer() {
        let out = super::guarded("send", || panic!("boom"));
        assert!(out.starts_with("error: internal fault in send (boom)"), "{out}");
        assert_eq!(super::guarded("stats", || "[1]".to_string()), "[1]");
    }
}
