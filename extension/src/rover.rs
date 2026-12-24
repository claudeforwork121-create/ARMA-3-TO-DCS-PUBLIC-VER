//! ROVER feed, server side (docs/design/rover.md): the DCS pilot's pod picture for the JTAC's device.
//!
//! rover/rover_feed.py on the pilot's PC connects here (TCP, `rover.json` "listen", default 7781)
//! and sends small JPEG frames: "ROV1", seq u32, width u16, height u16, length u32 (little-endian),
//! then the JPEG. Only the newest frame is kept. At most `fps` times a second the newest one goes to
//! Arma as base64 in pieces of `chunk` characters, one callback each:
//!     bridge, "rover", [seq, piece index, pieces, width, height, "base64..."]
//! Arma's server puts the pieces together and sends the picture to the players watching it.

use std::io::Read;
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

pub const MAGIC: &[u8; 4] = b"ROV1";
pub const HEADER: usize = 16;
pub const MAX_JPEG: usize = 256 * 1024;

#[derive(Debug, Clone, PartialEq)]
pub struct RoverConfig {
    pub listen: u16,
    pub fps: f64,
    /// base64 characters per callback (Arma's callback text is limited; keep well under 10k)
    pub chunk: usize,
}
fn default_listen() -> u16 {
    7781
}
fn default_fps() -> f64 {
    4.0
}
fn default_chunk() -> usize {
    6000
}

impl RoverConfig {
    pub fn parse(json: &str) -> Result<Self, String> {
        let v: serde_json::Value = serde_json::from_str(json).map_err(|e| format!("rover.json: {e}"))?;
        let num = |k: &str| v.get(k).map(|x| x.as_f64().ok_or(format!("rover.json: {k} must be a number"))).transpose();
        let c = RoverConfig {
            listen: num("listen")?.map(|x| x as u16).unwrap_or_else(default_listen),
            fps: num("fps")?.unwrap_or_else(default_fps),
            chunk: num("chunk")?.map(|x| x as usize).unwrap_or_else(default_chunk),
        };
        if !(0.5..=15.0).contains(&c.fps) {
            return Err("rover.json: fps must be 0.5 to 15".into());
        }
        if !(1000..=9000).contains(&c.chunk) || !c.chunk.is_multiple_of(4) {
            return Err("rover.json: chunk must be 1000 to 9000 and a multiple of 4".into());
        }
        Ok(c)
    }
}

pub fn b64(data: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for c in data.chunks(3) {
        let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32;
        for i in 0..4 {
            if i <= c.len() {
                out.push(T[(n >> (18 - 6 * i) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

/// The callback texts for one frame.
pub fn pieces(seq: u32, w: u16, h: u16, jpeg: &[u8], chunk: usize) -> Vec<String> {
    let s = b64(jpeg);
    let n = s.len().div_ceil(chunk).max(1);
    (0..n)
        .map(|i| {
            let part = &s[i * chunk..((i + 1) * chunk).min(s.len())];
            format!("[{seq},{i},{n},{w},{h},\"{part}\"]")
        })
        .collect()
}

/// Reads frames off one connection. Returns when it closes or sends junk.
pub fn read_frames<R: Read, F: FnMut(u32, u16, u16, Vec<u8>)>(r: &mut R, mut on_frame: F, stop: &AtomicBool) -> Result<(), String> {
    let mut hdr = [0u8; HEADER];
    loop {
        if stop.load(Ordering::Relaxed) {
            return Ok(());
        }
        match read_full(r, &mut hdr, stop) {
            Ok(true) => {}
            Ok(false) => return Ok(()),
            Err(e) => return Err(e),
        }
        if &hdr[0..4] != MAGIC {
            return Err("not a ROVER frame".into());
        }
        let seq = u32::from_le_bytes([hdr[4], hdr[5], hdr[6], hdr[7]]);
        let w = u16::from_le_bytes([hdr[8], hdr[9]]);
        let h = u16::from_le_bytes([hdr[10], hdr[11]]);
        let n = u32::from_le_bytes([hdr[12], hdr[13], hdr[14], hdr[15]]) as usize;
        if n == 0 || n > MAX_JPEG || w == 0 || h == 0 || w > 2048 || h > 2048 {
            return Err(format!("bad frame header (len {n}, {w}x{h})"));
        }
        let mut jpeg = vec![0u8; n];
        match read_full(r, &mut jpeg, stop) {
            Ok(true) => on_frame(seq, w, h, jpeg),
            Ok(false) => return Ok(()),
            Err(e) => return Err(e),
        }
    }
}

/// Fill `buf`; Ok(false) on a clean close before any byte. Read timeouts just retry (so `stop` is seen).
fn read_full<R: Read>(r: &mut R, buf: &mut [u8], stop: &AtomicBool) -> Result<bool, String> {
    let mut got = 0;
    while got < buf.len() {
        if stop.load(Ordering::Relaxed) {
            return Ok(false);
        }
        match r.read(&mut buf[got..]) {
            Ok(0) => return if got == 0 { Ok(false) } else { Err("connection closed mid-frame".into()) },
            Ok(k) => got += k,
            Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => continue,
            Err(e) => return Err(e.to_string()),
        }
    }
    Ok(true)
}

#[derive(Default)]
pub struct RoverStats {
    pub frames_in: AtomicU64,
    pub frames_out: AtomicU64,
    pub bad: AtomicU64,
}

type Latest = Arc<Mutex<Option<(u32, u16, u16, Vec<u8>)>>>;

pub struct Rover {
    pub cfg: RoverConfig,
    pub port: u16,
    pub stats: Arc<RoverStats>,
    stop: Arc<AtomicBool>,
    threads: Vec<JoinHandle<()>>,
}

impl Rover {
    /// `emit(function, data)` is called for every piece (from the sender thread).
    pub fn start<E: Fn(&str, String) + Send + 'static>(cfg: RoverConfig, emit: E) -> std::io::Result<Self> {
        let listener = TcpListener::bind(("0.0.0.0", cfg.listen))?;
        listener.set_nonblocking(true)?;
        let port = listener.local_addr()?.port();
        let stop = Arc::new(AtomicBool::new(false));
        let stats = Arc::new(RoverStats::default());
        let latest: Latest = Arc::new(Mutex::new(None));
        let mut threads = vec![];
        {
            let (stop, stats, latest) = (stop.clone(), stats.clone(), latest.clone());
            threads.push(thread::spawn(move || {
                // one feed at a time: a new connection replaces the old (the pilot restarted it)
                let current: Arc<Mutex<Option<Arc<AtomicBool>>>> = Arc::new(Mutex::new(None));
                while !stop.load(Ordering::Relaxed) {
                    match listener.accept() {
                        Ok((s, _)) => {
                            if let Some(old) = current.lock().unwrap().take() {
                                old.store(true, Ordering::Relaxed);
                            }
                            let mine = Arc::new(AtomicBool::new(false));
                            *current.lock().unwrap() = Some(mine.clone());
                            let (stop2, stats2, latest2) = (stop.clone(), stats.clone(), latest.clone());
                            thread::spawn(move || serve(s, mine, stop2, stats2, latest2));
                        }
                        Err(_) => thread::sleep(Duration::from_millis(50)),
                    }
                }
                let last = current.lock().unwrap().take();
                if let Some(old) = last {
                    old.store(true, Ordering::Relaxed);
                }
            }));
        }
        {
            let (stop, stats, latest, cfg2) = (stop.clone(), stats.clone(), latest.clone(), cfg.clone());
            threads.push(thread::spawn(move || {
                let period = Duration::from_secs_f64(1.0 / cfg2.fps);
                let mut sent: Option<u32> = None;
                let mut next = Instant::now();
                while !stop.load(Ordering::Relaxed) {
                    let frame = latest.lock().unwrap().as_ref().filter(|f| Some(f.0) != sent).map(|f| (f.0, f.1, f.2, f.3.clone()));
                    if let Some((seq, w, h, jpeg)) = frame {
                        for p in pieces(seq, w, h, &jpeg, cfg2.chunk) {
                            emit("rover", p);
                        }
                        sent = Some(seq);
                        stats.frames_out.fetch_add(1, Ordering::Relaxed);
                    }
                    next += period;
                    let now = Instant::now();
                    if next > now {
                        thread::sleep(next - now);
                    } else {
                        next = now;
                    }
                }
            }));
        }
        Ok(Rover { cfg, port, stats, stop, threads })
    }
}

fn serve(s: TcpStream, mine: Arc<AtomicBool>, stop: Arc<AtomicBool>, stats: Arc<RoverStats>, latest: Latest) {
    let _ = s.set_nonblocking(false);
    let _ = s.set_read_timeout(Some(Duration::from_millis(250)));
    let both = AtomicBool::new(false);
    let mut r = s;
    // stop when the bridge stops or a newer feed takes over
    let watcher = {
        let (mine, stop) = (mine.clone(), stop.clone());
        move || mine.load(Ordering::Relaxed) || stop.load(Ordering::Relaxed)
    };
    let res = read_frames(
        &mut WatchedRead { inner: &mut r, quit: &watcher, flag: &both },
        |seq, w, h, jpeg| {
            stats.frames_in.fetch_add(1, Ordering::Relaxed);
            *latest.lock().unwrap() = Some((seq, w, h, jpeg));
        },
        &both,
    );
    if res.is_err() {
        stats.bad.fetch_add(1, Ordering::Relaxed);
    }
}

/// A reader that raises `flag` once `quit()` says so, so read_frames sees it between retries.
struct WatchedRead<'a, R: Read, Q: Fn() -> bool> {
    inner: &'a mut R,
    quit: &'a Q,
    flag: &'a AtomicBool,
}

impl<R: Read, Q: Fn() -> bool> Read for WatchedRead<'_, R, Q> {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        if (self.quit)() {
            self.flag.store(true, Ordering::Relaxed);
        }
        self.inner.read(buf)
    }
}

impl Drop for Rover {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        for t in self.threads.drain(..) {
            let _ = t.join();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use std::sync::mpsc;

    fn frame(seq: u32, w: u16, h: u16, jpeg: &[u8]) -> Vec<u8> {
        let mut v = MAGIC.to_vec();
        v.extend_from_slice(&seq.to_le_bytes());
        v.extend_from_slice(&w.to_le_bytes());
        v.extend_from_slice(&h.to_le_bytes());
        v.extend_from_slice(&(jpeg.len() as u32).to_le_bytes());
        v.extend_from_slice(jpeg);
        v
    }

    #[test]
    fn base64_matches_the_standard() {
        assert_eq!(b64(b""), "");
        assert_eq!(b64(b"f"), "Zg==");
        assert_eq!(b64(b"fo"), "Zm8=");
        assert_eq!(b64(b"foo"), "Zm9v");
        assert_eq!(b64(b"foobar"), "Zm9vYmFy");
        assert_eq!(b64(&[0xff, 0xd8, 0xff]), "/9j/");
    }

    #[test]
    fn pieces_join_back() {
        let jpeg: Vec<u8> = (0..20000u32).map(|i| (i * 7 % 251) as u8).collect();
        let p = pieces(9, 320, 240, &jpeg, 6000);
        assert_eq!(p.len(), b64(&jpeg).len().div_ceil(6000));
        let joined: String = p
            .iter()
            .map(|s| {
                let v: serde_json::Value = serde_json::from_str(s).unwrap();
                assert_eq!(v[0], 9);
                assert_eq!(v[2], p.len());
                assert_eq!((v[3].as_u64(), v[4].as_u64()), (Some(320), Some(240)));
                v[5].as_str().unwrap().to_string()
            })
            .collect();
        assert_eq!(joined, b64(&jpeg));
        assert!(p.iter().all(|s| s.len() < 6100));
    }

    #[test]
    fn config_checks() {
        assert_eq!(RoverConfig::parse("{}").unwrap(), RoverConfig { listen: 7781, fps: 4.0, chunk: 6000 });
        assert!(RoverConfig::parse(r#"{"fps":30}"#).is_err());
        assert!(RoverConfig::parse(r#"{"chunk":20000}"#).is_err());
        assert!(RoverConfig::parse(r#"{"chunk":6001}"#).is_err());
    }

    #[test]
    fn reads_frames_and_refuses_junk() {
        let stop = AtomicBool::new(false);
        let mut data = frame(1, 10, 10, b"\xff\xd8one");
        data.extend(frame(2, 10, 10, b"\xff\xd8two"));
        let mut got = vec![];
        read_frames(&mut &data[..], |s, _, _, j| got.push((s, j)), &stop).unwrap();
        assert_eq!(got, vec![(1, b"\xff\xd8one".to_vec()), (2, b"\xff\xd8two".to_vec())]);
        assert!(read_frames(&mut &b"GET / HTTP/1.1\r\n\r\n"[..], |_, _, _, _| {}, &stop).is_err());
        let mut big = frame(3, 10, 10, b"x");
        big[12..16].copy_from_slice(&((MAX_JPEG + 1) as u32).to_le_bytes());
        assert!(read_frames(&mut &big[..], |_, _, _, _| {}, &stop).is_err());
        let cut = &frame(4, 10, 10, b"abcdef")[..18];
        assert!(read_frames(&mut &cut[..], |_, _, _, _| {}, &stop).is_err());
    }

    #[test]
    fn newest_frame_goes_to_arma_in_pieces_at_the_rate() {
        let (tx, rx) = mpsc::channel::<String>();
        let r = Rover::start(RoverConfig { listen: 0, fps: 5.0, chunk: 4000 }, move |f, d| {
            assert_eq!(f, "rover");
            let _ = tx.send(d);
        })
        .unwrap();
        let mut feed = TcpStream::connect(("127.0.0.1", r.port)).unwrap();
        let jpeg: Vec<u8> = (0..9000u32).map(|i| (i % 256) as u8).collect();
        // three frames at once: only the newest matters
        for s in 1..=3 {
            feed.write_all(&frame(s, 320, 320, &jpeg)).unwrap();
        }
        let t0 = Instant::now();
        let mut first = vec![];
        while first.len() < 3 && t0.elapsed() < Duration::from_secs(3) {
            if let Ok(p) = rx.recv_timeout(Duration::from_millis(200)) {
                first.push(p);
            }
        }
        let v: Vec<serde_json::Value> = first.iter().map(|s| serde_json::from_str(s).unwrap()).collect();
        assert_eq!(v[0][2], 3, "12000 base64 characters in 4000-character pieces");
        let seqs: Vec<u64> = v.iter().map(|x| x[0].as_u64().unwrap()).collect();
        assert!(seqs.iter().all(|&s| s == seqs[0]));
        // nothing more until a new frame comes (no resending the same picture)
        assert!(rx.recv_timeout(Duration::from_millis(500)).is_err() || r.stats.frames_out.load(Ordering::Relaxed) <= 2);
        // a second feed connection replaces the first
        let mut feed2 = TcpStream::connect(("127.0.0.1", r.port)).unwrap();
        feed2.write_all(&frame(100, 320, 320, b"\xff\xd8new")).unwrap();
        let t1 = Instant::now();
        let mut saw100 = false;
        while !saw100 && t1.elapsed() < Duration::from_secs(3) {
            if let Ok(p) = rx.recv_timeout(Duration::from_millis(200)) {
                saw100 = p.starts_with("[100,");
            }
        }
        assert!(saw100);
        assert!(r.stats.frames_in.load(Ordering::Relaxed) >= 2);
        drop(feed);
        drop(r); // stops and joins its threads
    }
}
