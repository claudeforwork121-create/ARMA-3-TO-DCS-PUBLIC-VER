//! Fuzzing the message paths: anything DCS or Arma can send must be refused or converted
//! cleanly, never panic (a panic in the DLL takes Arma down with it), and anything converted
//! must come out as SQF / JSON the other side can read.
//!
//! FUZZ_ROUNDS=1000000 cargo test --release --test fuzz   for a long run; the default is quick.

use bridge_core::{arma_to_wire, to_sqf, Crew, DcsMsg, SeqTracker, Transform, WeaponMap};
use std::net::SocketAddr;

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }
    fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
}

fn rounds() -> usize {
    std::env::var("FUZZ_ROUNDS").ok().and_then(|s| s.parse().ok()).unwrap_or(40_000)
}

fn tf() -> Transform {
    Transform::from_json_str(include_str!("../../config/transform.json")).unwrap()
}
fn wm() -> WeaponMap {
    WeaponMap::from_json_str(include_str!("../../config/weapon_map.json")).unwrap()
}

const DCS_SEEDS: &[&str] = &[
    r#"{"t":"hello","seq":1,"ts":0,"airframe":"AH-64D_BLK_II","dver":"2.9.10.4160","cal":"ok"}"#,
    r#"{"t":"jet","seq":9,"ts":1,"lat":41.98,"lon":44.11,"agl":900,"hdg":1.57,"pitch":0.1,"bank":-0.2,"vel":[0,150,0],"gear":1,"flaps":0.5,"ab":0,"gaz":-35.5,"gel":-12.25,"taz":3,"tel":4,"las":true}"#,
    r#"{"t":"wshot","seq":3,"ts":2,"id":77,"type":"GBU_12","cat":"bomb","lat":41.98,"lon":44.11,"agl":1500}"#,
    r#"{"t":"wpos","seq":4,"ts":3,"id":77,"lat":41.98,"lon":44.11,"agl":400,"vel":[1,2,3]}"#,
    r#"{"t":"wimp","seq":5,"ts":20,"id":77,"type":"GBU_12","lat":41.984185,"lon":44.113938,"agl":6,"vel":[0,300,-80]}"#,
    r#"{"t":"gun","seq":6,"ts":21,"on":true,"type":"GAU8_30_HE"}"#,
    r#"{"t":"jetdead","seq":7,"ts":22,"cause":"8"}"#,
    r#"{"t":"cm","seq":8,"ts":31,"flare":2,"chaff":1}"#,
    r#"{"t":"mission","seq":3,"ts":1,"map":"Caucasus","up":61.27,"lag":0.0417}"#,
    r#"{"t":"bldg","seq":4,"ts":2,"pts":[[41.984185,44.113938,9],[41.98,44.11,12.4]]}"#,
];

const ARMA_SEEDS: &[&str] = &[
    r#"{"t":"laser","id":"SABER 11","x":8000,"y":8000,"h":5.5,"code":1688}"#,
    r#"{"t":"laser_off","id":"SABER 11"}"#,
    r#"{"t":"strobe","id":"SABER 11","x":8000,"y":8000,"mode":"flash"}"#,
    r#"{"t":"unit","id":3,"side":"red","kind":"inf_rifle","x":8000,"y":8000,"lx":8000,"ly":8010}"#,
    r#"{"t":"hit","dmg":0.3,"by":"9K38"}"#,
    r#"{"t":"mwarn","x":8000,"y":8000}"#,
    r#"{"t":"hb"}"#,
];

// things that break parsers: odd numbers, types, sizes, characters
const NASTY: &[&str] = &[
    "1e308", "-1e308", "1e999", "NaN", "Infinity", "-0", "0.0000000001", "18446744073709551616",
    "-1", "9007199254740993", "\"x\"", "\"\"", "null", "true", "[]", "{}", "[1,2]", "[1,2,3,4]",
    "\"\\u0000\"", "\"\\\"]\"", "\"a\\\"b\"", "\"\u{1F600}\"", "\"]; hint 'x'; [\"",
];

fn mutate(rng: &mut Rng, seed: &str) -> Vec<u8> {
    let mut s: Vec<u8> = seed.as_bytes().to_vec();
    match rng.below(7) {
        0 => {
            let cut = rng.below(s.len() + 1);
            s.truncate(cut);
        }
        1 => {
            for _ in 0..1 + rng.below(4) {
                if s.is_empty() { break; }
                let i = rng.below(s.len());
                s[i] = (rng.next() & 0xff) as u8;
            }
        }
        2 | 3 => {
            // replace one value with something nasty
            let text = String::from_utf8_lossy(&s).to_string();
            let colons: Vec<usize> = text.match_indices(':').map(|(i, _)| i).collect();
            if let Some(&c) = colons.get(rng.below(colons.len().max(1))) {
                let rest = &text[c + 1..];
                let end = rest.find([',', '}']).unwrap_or(rest.len());
                let bad = NASTY[rng.below(NASTY.len())];
                s = format!("{}:{}{}", &text[..c], bad, &rest[end..]).into_bytes();
            }
        }
        4 => {
            // drop a field
            let text = String::from_utf8_lossy(&s).to_string();
            let commas: Vec<usize> = text.match_indices(',').map(|(i, _)| i).collect();
            if commas.len() >= 2 {
                let a = rng.below(commas.len() - 1);
                s = format!("{}{}", &text[..commas[a]], &text[commas[a + 1]..]).into_bytes();
            }
        }
        5 => {
            // huge arrays and strings
            let text = String::from_utf8_lossy(&s).to_string();
            let big = if rng.below(2) == 0 { format!("\"{}\"", "A".repeat(20_000)) } else { format!("[{}]", vec!["[1,2,3]"; 3000].join(",")) };
            s = text.replacen("\"t\":", &format!("\"pad\":{big},\"t\":"), 1).into_bytes();
        }
        _ => {
            s = (0..rng.below(300)).map(|_| (rng.next() & 0xff) as u8).collect();
        }
    }
    s
}

/// SQF data the DLL hands Arma must be one well-formed array: brackets and quotes balanced,
/// so parseSimpleArray reads it and nothing in it runs as code.
fn sqf_well_formed(d: &str) -> bool {
    let (mut depth, mut inq, mut prev_q) = (0i32, false, false);
    let b = d.as_bytes();
    let mut i = 0;
    while i < b.len() {
        let c = b[i];
        if inq {
            if c == b'"' {
                if i + 1 < b.len() && b[i + 1] == b'"' { i += 2; continue; }
                inq = false;
                prev_q = true;
            }
        } else {
            match c {
                b'"' => inq = true,
                b'[' => depth += 1,
                b']' => { depth -= 1; if depth < 0 { return false; } }
                _ => {}
            }
            let _ = prev_q;
        }
        i += 1;
    }
    !inq && depth == 0 && d.starts_with('[') && d.ends_with(']')
}

#[test]
fn dcs_messages_never_panic_and_always_give_good_sqf() {
    let (tf, wm) = (tf(), wm());
    let mut rng = Rng(0x9E37_79B9_7F4A_7C15);
    let (mut ok, mut refused) = (0, 0);
    for _ in 0..rounds() {
        let seed = DCS_SEEDS[rng.below(DCS_SEEDS.len())];
        let bytes = mutate(&mut rng, seed);
        match DcsMsg::parse(&bytes) {
            Ok(m) => {
                ok += 1;
                let (f, d) = to_sqf(&m, &tf, &wm);
                assert!(!f.is_empty());
                assert!(sqf_well_formed(&d), "bad SQF from {:?}:\n{d}", String::from_utf8_lossy(&bytes));
                assert!(!d.contains("NaN") && !d.contains("inf"), "non-finite number reached Arma: {d}");
            }
            Err(_) => refused += 1,
        }
    }
    assert!(ok > 100 && refused > 100, "fuzzer isn't reaching both paths: ok {ok} refused {refused}");
}

#[test]
fn arma_messages_never_panic_and_always_give_good_json() {
    let tf = tf();
    let mut rng = Rng(0xD1B5_4A32_D192_ED03);
    let (mut ok, mut refused) = (0, 0);
    for i in 0..rounds() {
        let seed = ARMA_SEEDS[rng.below(ARMA_SEEDS.len())];
        let bytes = mutate(&mut rng, seed);
        let text = String::from_utf8_lossy(&bytes);
        match arma_to_wire(&text, &tf, i as u64, 1.0) {
            Ok(w) => {
                ok += 1;
                let v: serde_json::Value = serde_json::from_str(&w).unwrap_or_else(|e| panic!("bad JSON to DCS ({e}): {w}"));
                assert!(v.get("t").and_then(|t| t.as_str()).is_some(), "{w}");
                assert!(w.len() <= 1200, "datagram over the 1200-byte limit: {} bytes", w.len());
            }
            Err(_) => refused += 1,
        }
    }
    assert!(ok > 100 && refused > 100, "fuzzer isn't reaching both paths: ok {ok} refused {refused}");
}

#[test]
fn trackers_never_panic_on_any_order_or_count() {
    let mut rng = Rng(0x1234_5678_9ABC_DEF1);
    let mut s = SeqTracker::default();
    let mut crew = Crew::default();
    let a: SocketAddr = "10.0.0.2:50000".parse().unwrap();
    let b: SocketAddr = "10.0.0.3:50001".parse().unwrap();
    let mut t = 0.0;
    for _ in 0..rounds() {
        let seq = match rng.below(4) { 0 => 0, 1 => u64::MAX - rng.below(3) as u64, _ => rng.next() % 5000 };
        let ts = match rng.below(5) { 0 => f64::NAN, 1 => -1e9, 2 => 1e300, _ => (rng.next() % 100_000) as f64 / 10.0 };
        s.accept_ts(seq, ts);
        s.accept(seq);
        t += 0.01;
        let j = format!(r#"{{"t":"jet","seq":{},"ts":{},"lat":41.98,"lon":44.11,"agl":30,"hdg":0,"pitch":0,"bank":0}}"#, seq % 100_000, (rng.next() % 1000) as f64);
        if let Ok(m) = DcsMsg::parse(j.as_bytes()) {
            let _ = crew.admit(if rng.below(2) == 0 { a } else { b }, t, m);
        }
    }
}

#[test]
fn extreme_but_valid_numbers_never_reach_arma_as_inf_or_nan() {
    let (tf, wm) = (tf(), wm());
    for v in ["1e308", "-1e308", "1e200", "0", "-90", "90", "180", "-180", "5e-324"] {
        for (k, msg) in [
            ("lat", format!(r#"{{"t":"jet","seq":1,"ts":1,"lat":{v},"lon":44.11,"agl":900,"hdg":0,"pitch":0,"bank":0}}"#)),
            ("lon", format!(r#"{{"t":"jet","seq":1,"ts":1,"lat":41.98,"lon":{v},"agl":900,"hdg":0,"pitch":0,"bank":0}}"#)),
            ("agl", format!(r#"{{"t":"wimp","seq":1,"ts":1,"id":1,"type":"GBU_12","lat":41.98,"lon":44.11,"agl":{v},"vel":[{v},0,0]}}"#)),
            ("hdg", format!(r#"{{"t":"jet","seq":1,"ts":1,"lat":41.98,"lon":44.11,"agl":900,"hdg":{v},"pitch":{v},"bank":0}}"#)),
            ("pts", format!(r#"{{"t":"bldg","seq":1,"ts":1,"pts":[[{v},{v},{v}]]}}"#)),
        ] {
            if let Ok(m) = DcsMsg::parse(msg.as_bytes()) {
                let (_, d) = to_sqf(&m, &tf, &wm);
                let low = d.to_lowercase();
                assert!(!low.contains("inf") && !low.contains("nan"), "{k}={v} gave {d}");
            }
        }
    }
}
