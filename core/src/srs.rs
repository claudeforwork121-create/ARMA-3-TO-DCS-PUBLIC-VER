//! SRS (DCS-SimpleRadioStandalone) wire protocol: radio step R1 (design/radio-srs.md, Part A).
//!
//! Written from the protocol document `PROTOCOL.md` in ciribob/DCS-SimpleRadioStandalone
//! (read at commit db2a8b1, 14 Dec 2026). No SRS code is copied.
//!
//! - Control: TCP, one compact JSON object per line ([`Envelope`], [`encode_line`], [`LineBuf`]).
//! - Voice: UDP datagrams ([`VoicePacket`]), plus the 22-byte ping ([`classify`]).
//! - Who hears what: [`Radio::can_hear`] (500 Hz, same modulation; guard ignores modulation).
//! - A small blocking client ([`SrsClient`]) that joins a server, keeps the voice path alive
//!   and sends and receives packets. Audio stays opaque Opus bytes here; encoding is the
//!   radio app's and the voice service's job.

use serde::{Deserialize, Serialize};
use std::collections::hash_map::RandomState;
use std::hash::{BuildHasher, Hasher};
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpStream, ToSocketAddrs, UdpSocket};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

/// Sent as our `Version`. The server only checks it is at least [`MIN_VERSION`].
pub const CLIENT_VERSION: &str = "2.1.0.0";
pub const MIN_VERSION: [u32; 4] = [1, 9, 0, 0];
pub const DEFAULT_PORT: u16 = 5002;
pub const GUID_LEN: usize = 22;
pub const RADIO_SLOTS: usize = 11;
/// header 6 + one 10-byte frequency segment + 57-byte trailer
pub const MIN_VOICE_LEN: usize = 73;
const TRAILER: usize = 57;
const FREQ_SEG: usize = 10;
pub const PING_EVERY: Duration = Duration::from_secs(15);
pub const SILENCE_TIMEOUT: Duration = Duration::from_secs(42);
pub const STATE_REFRESH: Duration = Duration::from_secs(180);
/// A control line longer than this is junk; the buffer is dropped rather than grown forever.
pub const MAX_LINE: usize = 1 << 20;

pub mod msg {
    pub const UPDATE: u8 = 0;
    pub const PING: u8 = 1;
    pub const SYNC: u8 = 2;
    pub const RADIO_UPDATE: u8 = 3;
    pub const SERVER_SETTINGS: u8 = 4;
    pub const CLIENT_DISCONNECT: u8 = 5;
    pub const VERSION_MISMATCH: u8 = 6;
    pub const EAM_PASSWORD: u8 = 7;
    pub const EAM_DISCONNECT: u8 = 8;
    pub const GATEWAY_FULL_UPDATE: u8 = 9;
    pub const GATEWAY_METADATA_UPDATE: u8 = 10;
    pub const GATEWAY_DISCONNECT: u8 = 11;
}

pub mod modulation {
    pub const AM: u8 = 0;
    pub const FM: u8 = 1;
    pub const INTERCOM: u8 = 2;
    pub const DISABLED: u8 = 3;
    pub const HAVEQUICK: u8 = 4;
    pub const SATCOM: u8 = 5;
    pub const MIDS: u8 = 6;
    pub const SINCGARS: u8 = 7;
    pub fn known(m: u8) -> bool {
        m <= SINCGARS
    }
}

pub mod coalition {
    pub const SPECTATOR: u8 = 0;
    pub const RED: u8 = 1;
    pub const BLUE: u8 = 2;
}

// ------------------------------------------------------------------ identity

/// A new 22-character client GUID: 16 random bytes, URL-safe base64, no padding.
pub fn new_guid() -> String {
    let mut bytes = [0u8; 16];
    for (i, chunk) in bytes.chunks_mut(8).enumerate() {
        let mut h = RandomState::new().build_hasher();
        h.write_u64(i as u64);
        h.write_u128(Instant::now().elapsed().as_nanos());
        chunk.copy_from_slice(&h.finish().to_le_bytes());
    }
    let s = b64_nopad(&bytes);
    debug_assert_eq!(s.len(), GUID_LEN);
    s
}

fn b64_nopad(data: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let mut out = String::with_capacity((data.len() * 4).div_ceil(3));
    for c in data.chunks(3) {
        let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32;
        let k = c.len() + 1;
        for i in 0..k {
            out.push(T[(n >> (18 - 6 * i) & 63) as usize] as char);
        }
    }
    out
}

pub fn valid_guid(g: &[u8]) -> bool {
    g.len() == GUID_LEN && g.iter().all(|b| b.is_ascii_graphic())
}

/// "2.4.1.0" -> true when it parses (1-4 numeric parts) and is at least [`MIN_VERSION`].
pub fn version_ok(v: &str) -> bool {
    let parts: Vec<&str> = v.split('.').collect();
    if parts.is_empty() || parts.len() > 4 {
        return false;
    }
    let mut n = [0u32; 4];
    for (i, p) in parts.iter().enumerate() {
        match p.parse::<u32>() {
            Ok(x) => n[i] = x,
            Err(_) => return false,
        }
    }
    n >= MIN_VERSION
}

// ------------------------------------------------------------------ control objects

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Radio {
    #[serde(rename = "IntercomUnitId", default)]
    pub intercom_unit_id: u32,
    #[serde(rename = "Model", default)]
    pub model: String,
    #[serde(rename = "Name", default)]
    pub name: String,
    #[serde(default)]
    pub enc: bool,
    #[serde(rename = "encKey", default)]
    pub enc_key: u8,
    /// Hz
    #[serde(default = "one")]
    pub freq: f64,
    #[serde(default = "disabled")]
    pub modulation: u8,
    #[serde(default)]
    pub retransmit: bool,
    /// guard / secondary, Hz
    #[serde(rename = "secFreq", default = "one")]
    pub sec_freq: f64,
}

fn one() -> f64 {
    1.0
}
fn disabled() -> u8 {
    modulation::DISABLED
}

impl Default for Radio {
    /// An unused slot: freq 1, secFreq 1, DISABLED.
    fn default() -> Self {
        Radio { intercom_unit_id: 0, model: String::new(), name: String::new(), enc: false, enc_key: 0, freq: 1.0, modulation: modulation::DISABLED, retransmit: false, sec_freq: 1.0 }
    }
}

impl Radio {
    /// A radio tuned to `freq_hz` on `modulation`, with an opaque model and name (cut to 32 characters).
    pub fn tuned(model: &str, name: &str, freq_hz: f64, modulation: u8) -> Self {
        Radio { model: clip32(model), name: clip32(name), freq: freq_hz, modulation, ..Default::default() }
    }

    /// PROTOCOL.md 5.3: primary within 500 Hz (strictly), above 10 kHz, same modulation;
    /// guard within 500 Hz and above 10 kHz, any modulation. DISABLED or unknown never matches.
    pub fn can_hear(&self, freq_hz: f64, m: u8) -> bool {
        if self.modulation == modulation::DISABLED || !modulation::known(self.modulation) || !modulation::known(m) {
            return false;
        }
        let primary = self.freq > 10_000.0 && (self.freq - freq_hz).abs() < 500.0 && self.modulation == m;
        let guard = self.sec_freq > 10_000.0 && (self.sec_freq - freq_hz).abs() < 500.0;
        primary || guard
    }

    /// Key this radio sends with (0 = clear).
    pub fn tx_key(&self) -> u8 {
        if self.enc { self.enc_key } else { 0 }
    }
}

fn clip32(s: &str) -> String {
    s.chars().filter(|c| c.is_ascii_alphanumeric() || *c == ' ' || *c == '-' || *c == '/').take(32).collect()
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Iff {
    #[serde(default = "iff_disabled")]
    pub control: i32,
    #[serde(default = "minus_one")]
    pub mic: i32,
    #[serde(default = "minus_one")]
    pub mode1: i32,
    #[serde(default = "minus_one")]
    pub mode2: i32,
    #[serde(default = "minus_one")]
    pub mode3: i32,
    #[serde(default)]
    pub mode4: bool,
    #[serde(default)]
    pub status: i32,
}
fn iff_disabled() -> i32 {
    2
}
fn minus_one() -> i32 {
    -1
}
impl Default for Iff {
    fn default() -> Self {
        Iff { control: 2, mic: -1, mode1: -1, mode2: -1, mode3: -1, mode4: false, status: 0 }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Ambient {
    #[serde(rename = "abType", default)]
    pub ab_type: String,
    #[serde(default)]
    pub vol: f64,
}
impl Default for Ambient {
    fn default() -> Self {
        Ambient { ab_type: String::new(), vol: 0.0 }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RadioInfo {
    #[serde(default)]
    pub ambient: Ambient,
    #[serde(default)]
    pub iff: Iff,
    /// Exactly 11: 0 is intercom, 1-10 radios. Use [`RadioInfo::with_radios`].
    pub radios: Vec<Radio>,
    #[serde(default)]
    pub unit: String,
    #[serde(rename = "unitId", default)]
    pub unit_id: u32,
}

impl RadioInfo {
    /// Up to 10 radios go into slots 1.. ; slot 0 (intercom) is off; the rest are unused.
    pub fn with_radios(unit: &str, unit_id: u32, radios: &[Radio]) -> Self {
        let mut slots = vec![Radio::default(); RADIO_SLOTS];
        for (i, r) in radios.iter().take(RADIO_SLOTS - 1).enumerate() {
            slots[i + 1] = r.clone();
        }
        RadioInfo { ambient: Ambient::default(), iff: Iff::default(), radios: slots, unit: unit.to_string(), unit_id }
    }

    pub fn is_valid(&self) -> bool {
        self.radios.len() == RADIO_SLOTS
    }

    /// Index of the first radio (1..) that hears this frequency segment and can decrypt it.
    pub fn hearing_radio(&self, seg: &FreqSeg, strict_encryption: bool) -> Option<usize> {
        (1..self.radios.len()).find(|&i| {
            let r = &self.radios[i];
            r.can_hear(seg.freq, seg.modulation) && (r.tx_key() == seg.enc_key || (seg.enc_key == 0 && !strict_encryption))
        })
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct LatLng {
    pub lat: f64,
    pub lng: f64,
    pub alt: f64,
}

impl LatLng {
    /// Rounded to five decimals as the protocol asks.
    pub fn rounded(lat: f64, lng: f64, alt: f64) -> Self {
        let r = |v: f64| (v * 1e5).round() / 1e5;
        LatLng { lat: r(lat), lng: r(lng), alt: r(alt) }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SrsClientInfo {
    #[serde(rename = "ClientGuid")]
    pub guid: String,
    #[serde(rename = "Name", default)]
    pub name: String,
    #[serde(rename = "Coalition", default)]
    pub coalition: u8,
    #[serde(rename = "AllowRecord", default)]
    pub allow_record: bool,
    #[serde(rename = "Seat", default, skip_serializing_if = "Option::is_none")]
    pub seat: Option<i32>,
    #[serde(rename = "RadioInfo", default, skip_serializing_if = "Option::is_none")]
    pub radio_info: Option<RadioInfo>,
    #[serde(rename = "LatLngPosition", default, skip_serializing_if = "Option::is_none")]
    pub position: Option<LatLng>,
    #[serde(rename = "Gateway", default, skip_serializing_if = "Option::is_none")]
    pub gateway: Option<bool>,
    #[serde(rename = "DISEntityId", default, skip_serializing_if = "Option::is_none")]
    pub dis_entity_id: Option<i64>,
    #[serde(rename = "GatewayClient", default, skip_serializing_if = "Option::is_none")]
    pub gateway_client: Option<bool>,
}

impl SrsClientInfo {
    pub fn new(guid: &str, name: &str, coalition: u8, radio_info: RadioInfo) -> Self {
        SrsClientInfo { guid: guid.to_string(), name: name.to_string(), coalition, allow_record: false, seat: None, radio_info: Some(radio_info), position: None, gateway: None, dis_entity_id: None, gateway_client: None }
    }
}

/// One control message. `MsgType` and `Version` are always present.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Envelope {
    #[serde(rename = "Client", default, skip_serializing_if = "Option::is_none")]
    pub client: Option<SrsClientInfo>,
    #[serde(rename = "MsgType")]
    pub msg_type: u8,
    #[serde(rename = "Clients", default, skip_serializing_if = "Option::is_none")]
    pub clients: Option<Vec<SrsClientInfo>>,
    #[serde(rename = "ServerSettings", default, skip_serializing_if = "Option::is_none")]
    pub server_settings: Option<std::collections::HashMap<String, String>>,
    #[serde(rename = "ExternalAWACSModePassword", default, skip_serializing_if = "Option::is_none")]
    pub eam_password: Option<String>,
    #[serde(rename = "Version", default)]
    pub version: String,
}

impl Envelope {
    pub fn new(msg_type: u8, client: Option<SrsClientInfo>) -> Self {
        Envelope { client, msg_type, clients: None, server_settings: None, eam_password: None, version: CLIENT_VERSION.to_string() }
    }

    /// `SYNC` handshake: the client object with radios.
    pub fn sync(c: &SrsClientInfo) -> Self {
        Self::new(msg::SYNC, Some(c.clone()))
    }

    /// `RADIO_UPDATE`: metadata and radio state.
    pub fn radio_update(c: &SrsClientInfo) -> Self {
        Self::new(msg::RADIO_UPDATE, Some(c.clone()))
    }

    /// `UPDATE`: metadata only (RadioInfo removed, as the protocol requires).
    pub fn update(c: &SrsClientInfo) -> Self {
        let mut c = c.clone();
        c.radio_info = None;
        Self::new(msg::UPDATE, Some(c))
    }

    /// External AWACS Mode: ask for a coalition by password.
    pub fn eam_password(c: &SrsClientInfo, password: &str) -> Self {
        let mut e = Self::new(msg::EAM_PASSWORD, Some(SrsClientInfo { radio_info: None, ..c.clone() }));
        e.eam_password = Some(password.to_string());
        e
    }
}

/// One line on the wire: compact JSON + LF.
pub fn encode_line(e: &Envelope) -> Vec<u8> {
    let mut v = serde_json::to_vec(e).expect("envelope serializes");
    v.push(b'\n');
    v
}

/// Parse one received line. `None` for anything that isn't a valid envelope (ignored, per 4.12).
pub fn decode_line(line: &[u8]) -> Option<Envelope> {
    let s = std::str::from_utf8(line).ok()?.trim_end_matches(['\r', '\n', ' ', '\t']);
    if s.is_empty() {
        return None;
    }
    serde_json::from_str::<Envelope>(s).ok()
}

/// Splits a TCP byte stream into LF-terminated lines.
#[derive(Default)]
pub struct LineBuf {
    buf: Vec<u8>,
}

impl LineBuf {
    pub fn push(&mut self, data: &[u8]) -> Vec<Vec<u8>> {
        self.buf.extend_from_slice(data);
        let mut out = Vec::new();
        while let Some(i) = self.buf.iter().position(|&b| b == b'\n') {
            let line: Vec<u8> = self.buf.drain(..=i).collect();
            out.push(line[..line.len() - 1].to_vec());
        }
        if self.buf.len() > MAX_LINE {
            self.buf.clear();
        }
        out
    }
}

// ------------------------------------------------------------------ voice

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FreqSeg {
    /// Hz
    pub freq: f64,
    pub modulation: u8,
    pub enc_key: u8,
}

#[derive(Debug, Clone, PartialEq)]
pub struct VoicePacket {
    /// One raw Opus frame (16 kHz mono in, 40 ms) or empty to open a path.
    pub audio: Vec<u8>,
    pub freqs: Vec<FreqSeg>,
    pub unit_id: u32,
    pub packet_number: u64,
    pub retransmissions: u8,
    pub tx_guid: String,
    pub sender_guid: String,
}

#[derive(Debug, PartialEq)]
pub enum Datagram {
    /// Exactly 22 bytes: a liveness ping or its echo.
    Ping(String),
    Voice(VoicePacket),
    /// Too short, 23-72 bytes, or malformed: discard.
    Junk,
}

#[derive(Debug, PartialEq)]
pub enum VoiceError {
    NoFrequency,
    BadGuid,
    TooLong,
}

impl VoicePacket {
    pub fn encode(&self) -> Result<Vec<u8>, VoiceError> {
        if self.freqs.is_empty() {
            return Err(VoiceError::NoFrequency);
        }
        if !valid_guid(self.tx_guid.as_bytes()) || !valid_guid(self.sender_guid.as_bytes()) {
            return Err(VoiceError::BadGuid);
        }
        let flen = self.freqs.len() * FREQ_SEG;
        let total = 6 + self.audio.len() + flen + TRAILER;
        if total > u16::MAX as usize || self.audio.len() > u16::MAX as usize {
            return Err(VoiceError::TooLong);
        }
        let mut v = Vec::with_capacity(total);
        v.extend_from_slice(&(total as u16).to_le_bytes());
        v.extend_from_slice(&(self.audio.len() as u16).to_le_bytes());
        v.extend_from_slice(&(flen as u16).to_le_bytes());
        v.extend_from_slice(&self.audio);
        for f in &self.freqs {
            v.extend_from_slice(&f.freq.to_le_bytes());
            v.push(f.modulation);
            v.push(f.enc_key);
        }
        v.extend_from_slice(&self.unit_id.to_le_bytes());
        v.extend_from_slice(&self.packet_number.to_le_bytes());
        v.push(self.retransmissions);
        v.extend_from_slice(self.tx_guid.as_bytes());
        v.extend_from_slice(self.sender_guid.as_bytes());
        Ok(v)
    }
}

/// Classify a received datagram (PROTOCOL.md 5.1-5.2). The transport's size is authoritative;
/// `PacketLength` is ignored.
pub fn classify(d: &[u8]) -> Datagram {
    if d.len() == GUID_LEN {
        return match std::str::from_utf8(d) {
            Ok(s) if valid_guid(d) => Datagram::Ping(s.to_string()),
            _ => Datagram::Junk,
        };
    }
    if d.len() < MIN_VOICE_LEN {
        return Datagram::Junk;
    }
    let u16_at = |i: usize| u16::from_le_bytes([d[i], d[i + 1]]) as usize;
    let alen = u16_at(2);
    let flen = u16_at(4);
    if flen == 0 || flen % FREQ_SEG != 0 || 6 + alen + flen + TRAILER != d.len() {
        return Datagram::Junk;
    }
    let audio = d[6..6 + alen].to_vec();
    let mut freqs = Vec::with_capacity(flen / FREQ_SEG);
    let mut p = 6 + alen;
    for _ in 0..flen / FREQ_SEG {
        let mut f = [0u8; 8];
        f.copy_from_slice(&d[p..p + 8]);
        let freq = f64::from_le_bytes(f);
        if !freq.is_finite() {
            return Datagram::Junk;
        }
        freqs.push(FreqSeg { freq, modulation: d[p + 8], enc_key: d[p + 9] });
        p += FREQ_SEG;
    }
    let unit_id = u32::from_le_bytes([d[p], d[p + 1], d[p + 2], d[p + 3]]);
    let mut pn = [0u8; 8];
    pn.copy_from_slice(&d[p + 4..p + 12]);
    let packet_number = u64::from_le_bytes(pn);
    let retransmissions = d[p + 12];
    let tx = &d[p + 13..p + 13 + GUID_LEN];
    let sender = &d[p + 13 + GUID_LEN..p + 13 + 2 * GUID_LEN];
    if !valid_guid(tx) || !valid_guid(sender) {
        return Datagram::Junk;
    }
    Datagram::Voice(VoicePacket {
        audio,
        freqs,
        unit_id,
        packet_number,
        retransmissions,
        tx_guid: String::from_utf8_lossy(tx).into_owned(),
        sender_guid: String::from_utf8_lossy(sender).into_owned(),
    })
}

// ------------------------------------------------------------------ client

/// Something the client heard: a control message or a voice packet from another client.
#[derive(Debug)]
#[allow(clippy::large_enum_variant)]
pub enum Event {
    Control(Envelope),
    Voice(VoicePacket),
    /// The server echoed our ping: voice may now be sent.
    VoiceReady,
    /// The TCP connection closed.
    Disconnected,
}

/// Blocking SRS client: one TCP control connection, one UDP voice socket, two background
/// threads (control reader, voice reader + pinger). Events come out of [`SrsClient::events`].
pub struct SrsClient {
    pub guid: String,
    info: Arc<Mutex<SrsClientInfo>>,
    tcp: Arc<Mutex<TcpStream>>,
    udp: Arc<UdpSocket>,
    server: SocketAddr,
    ready: Arc<AtomicBool>,
    stop: Arc<AtomicBool>,
    packet_no: AtomicU64,
    last_tx: Mutex<Instant>,
    pub events: Receiver<Event>,
}

impl SrsClient {
    /// Connect, send `SYNC`, optionally ask for a coalition by EAM password, and start pinging.
    pub fn connect<A: ToSocketAddrs>(addr: A, mut info: SrsClientInfo, eam_password: Option<&str>) -> std::io::Result<Self> {
        let server = addr.to_socket_addrs()?.next().ok_or_else(|| std::io::Error::new(std::io::ErrorKind::NotFound, "no address"))?;
        if !valid_guid(info.guid.as_bytes()) {
            info.guid = new_guid();
        }
        if info.radio_info.as_ref().map(|r| !r.is_valid()).unwrap_or(true) {
            info.radio_info = Some(RadioInfo::with_radios("", 0, &[]));
        }
        let tcp = TcpStream::connect_timeout(&server, Duration::from_secs(5))?;
        tcp.set_nodelay(true).ok();
        let bind: SocketAddr = if server.is_ipv4() { "0.0.0.0:0".parse().unwrap() } else { "[::]:0".parse().unwrap() };
        let udp = UdpSocket::bind(bind)?;
        udp.set_read_timeout(Some(Duration::from_millis(250)))?;
        let (tx, rx) = channel();
        let c = SrsClient {
            guid: info.guid.clone(),
            info: Arc::new(Mutex::new(info)),
            tcp: Arc::new(Mutex::new(tcp)),
            udp: Arc::new(udp),
            server,
            ready: Arc::new(AtomicBool::new(false)),
            stop: Arc::new(AtomicBool::new(false)),
            packet_no: AtomicU64::new(1),
            last_tx: Mutex::new(Instant::now()),
            events: rx,
        };
        c.send_control(&Envelope::sync(&c.info.lock().unwrap()))?;
        if let Some(pw) = eam_password {
            c.send_control(&Envelope::eam_password(&c.info.lock().unwrap(), pw))?;
        }
        c.spawn_control_reader(tx.clone())?;
        c.spawn_voice(tx);
        Ok(c)
    }

    fn send_control(&self, e: &Envelope) -> std::io::Result<()> {
        let mut t = self.tcp.lock().unwrap();
        t.write_all(&encode_line(e))?;
        *self.last_tx.lock().unwrap() = Instant::now();
        Ok(())
    }

    fn spawn_control_reader(&self, tx: Sender<Event>) -> std::io::Result<()> {
        let mut stream = self.tcp.lock().unwrap().try_clone()?;
        stream.set_read_timeout(Some(Duration::from_millis(250)))?;
        let stop = self.stop.clone();
        thread::spawn(move || {
            let mut lb = LineBuf::default();
            let mut buf = [0u8; 8192];
            while !stop.load(Ordering::Relaxed) {
                match stream.read(&mut buf) {
                    Ok(0) => {
                        let _ = tx.send(Event::Disconnected);
                        break;
                    }
                    Ok(n) => {
                        for line in lb.push(&buf[..n]) {
                            if let Some(e) = decode_line(&line) {
                                let _ = tx.send(Event::Control(e));
                            }
                        }
                    }
                    Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => continue,
                    Err(_) => {
                        let _ = tx.send(Event::Disconnected);
                        break;
                    }
                }
            }
        });
        Ok(())
    }

    fn spawn_voice(&self, tx: Sender<Event>) {
        let udp = self.udp.clone();
        let server = self.server;
        let guid = self.guid.clone();
        let ready = self.ready.clone();
        let stop = self.stop.clone();
        thread::spawn(move || {
            let mut last_ping = Instant::now() - PING_EVERY;
            let mut last_heard = Instant::now();
            let mut buf = vec![0u8; 65536];
            while !stop.load(Ordering::Relaxed) {
                if last_ping.elapsed() >= PING_EVERY {
                    let _ = udp.send_to(guid.as_bytes(), server);
                    last_ping = Instant::now();
                }
                if last_heard.elapsed() >= SILENCE_TIMEOUT {
                    // path dead: not ready until the next echo
                    ready.store(false, Ordering::Relaxed);
                    last_heard = Instant::now();
                    last_ping = Instant::now() - PING_EVERY;
                }
                match udp.recv_from(&mut buf) {
                    Ok((n, from)) if from.ip() == server.ip() => {
                        last_heard = Instant::now();
                        match classify(&buf[..n]) {
                            Datagram::Ping(_) => {
                                if !ready.swap(true, Ordering::Relaxed) {
                                    let _ = tx.send(Event::VoiceReady);
                                }
                            }
                            Datagram::Voice(p) if p.sender_guid != guid => {
                                let _ = tx.send(Event::Voice(p));
                            }
                            _ => {}
                        }
                    }
                    _ => {}
                }
            }
        });
    }

    pub fn voice_ready(&self) -> bool {
        self.ready.load(Ordering::Relaxed)
    }

    /// Send one Opus frame on the given radio slots (1-10). Pacing (one 40 ms frame per 40 ms)
    /// is the caller's job. Returns false if voice isn't ready or no slot is usable.
    pub fn send_voice(&self, opus_frame: &[u8], slots: &[usize]) -> std::io::Result<bool> {
        if !self.voice_ready() {
            return Ok(false);
        }
        let (freqs, unit_id) = {
            let info = self.info.lock().unwrap();
            let ri = match &info.radio_info {
                Some(r) => r,
                None => return Ok(false),
            };
            let f: Vec<FreqSeg> = slots
                .iter()
                .filter_map(|&s| ri.radios.get(s))
                .filter(|r| r.modulation != modulation::DISABLED && r.freq > 10_000.0)
                .map(|r| FreqSeg { freq: r.freq, modulation: r.modulation, enc_key: r.tx_key() })
                .collect();
            (f, ri.unit_id)
        };
        if freqs.is_empty() {
            return Ok(false);
        }
        let p = VoicePacket {
            audio: opus_frame.to_vec(),
            freqs,
            unit_id,
            packet_number: self.packet_no.fetch_add(1, Ordering::Relaxed),
            retransmissions: 0,
            tx_guid: self.guid.clone(),
            sender_guid: self.guid.clone(),
        };
        let bytes = p.encode().map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidInput, format!("{e:?}")))?;
        self.udp.send_to(&bytes, self.server)?;
        Ok(true)
    }

    /// Change radios and/or position and tell the server (`RADIO_UPDATE`).
    pub fn update<F: FnOnce(&mut SrsClientInfo)>(&self, f: F) -> std::io::Result<()> {
        let e = {
            let mut info = self.info.lock().unwrap();
            f(&mut info);
            Envelope::radio_update(&info)
        };
        self.send_control(&e)
    }

    /// Call now and then: re-sends state if nothing went out for 180 s.
    pub fn keepalive(&self) -> std::io::Result<()> {
        if self.last_tx.lock().unwrap().elapsed() >= STATE_REFRESH {
            let e = Envelope::radio_update(&self.info.lock().unwrap());
            self.send_control(&e)?;
        }
        Ok(())
    }

    /// The radio slot (1..) that would hear this packet, for the receiver's mixer.
    pub fn hearing_slot(&self, p: &VoicePacket) -> Option<usize> {
        let info = self.info.lock().unwrap();
        let ri = info.radio_info.as_ref()?;
        p.freqs.iter().find_map(|f| ri.hearing_radio(f, false))
    }

    pub fn close(&self) {
        self.stop.store(true, Ordering::Relaxed);
        let _ = self.tcp.lock().unwrap().shutdown(std::net::Shutdown::Both);
    }
}

impl Drop for SrsClient {
    fn drop(&mut self) {
        self.close();
    }
}

// ------------------------------------------------------------------ tests

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::TcpListener;

    const G: &str = "ufYS_WlLVkmFPjqCgxz6GA";

    fn hex(s: &str) -> Vec<u8> {
        s.split_whitespace().map(|b| u8::from_str_radix(b, 16).unwrap()).collect()
    }

    #[test]
    fn protocol_example_datagram_round_trips() {
        // PROTOCOL.md 5.6: 79 bytes, 100 Hz, HAVEQUICK, unit 1, packet 1, 4 relays.
        let mut want = hex("4F 00 06 00 0A 00 00 01 02 03 04 05 00 00 00 00 00 00 59 40 04 00 01 00 00 00 01 00 00 00 00 00 00 00 04");
        want.extend_from_slice(G.as_bytes());
        want.extend_from_slice(G.as_bytes());
        assert_eq!(want.len(), 79);
        let p = VoicePacket {
            audio: vec![0, 1, 2, 3, 4, 5],
            freqs: vec![FreqSeg { freq: 100.0, modulation: modulation::HAVEQUICK, enc_key: 0 }],
            unit_id: 1,
            packet_number: 1,
            retransmissions: 4,
            tx_guid: G.into(),
            sender_guid: G.into(),
        };
        assert_eq!(p.encode().unwrap(), want);
        assert_eq!(classify(&want), Datagram::Voice(p));
    }

    #[test]
    fn datagram_sizes() {
        assert_eq!(classify(G.as_bytes()), Datagram::Ping(G.into()));
        assert_eq!(classify(&[0u8; 21]), Datagram::Junk);
        assert_eq!(classify(&[0u8; 50]), Datagram::Junk);
        // smallest valid voice datagram: one frequency, no audio
        let p = VoicePacket { audio: vec![], freqs: vec![FreqSeg { freq: 251e6, modulation: 0, enc_key: 0 }], unit_id: 0, packet_number: 9, retransmissions: 0, tx_guid: G.into(), sender_guid: G.into() };
        let b = p.encode().unwrap();
        assert_eq!(b.len(), MIN_VOICE_LEN);
        assert_eq!(classify(&b), Datagram::Voice(p.clone()));
        // PacketLength is ignored
        let mut c = b.clone();
        c[0] = 0xFF;
        assert_eq!(classify(&c), Datagram::Voice(p.clone()));
        // a truncated one, and a broken frequency length, are junk
        assert_eq!(classify(&b[..b.len() - 1]), Datagram::Junk);
        let mut d = b.clone();
        d[4] = 9;
        assert_eq!(classify(&d), Datagram::Junk);
        // no frequency can't be sent
        assert_eq!(VoicePacket { freqs: vec![], ..p }.encode(), Err(VoiceError::NoFrequency));
    }

    #[test]
    fn classify_never_panics_on_noise() {
        let mut x: u64 = 0x9E3779B97F4A7C15;
        for len in 0..400usize {
            let mut v = vec![0u8; len];
            for b in v.iter_mut() {
                x ^= x << 13;
                x ^= x >> 7;
                x ^= x << 17;
                *b = x as u8;
            }
            if len >= 6 {
                // make some of them plausible headers
                let alen = (len.saturating_sub(6 + 10 + TRAILER)) as u16;
                v[2..4].copy_from_slice(&alen.to_le_bytes());
                v[4..6].copy_from_slice(&10u16.to_le_bytes());
            }
            let _ = classify(&v);
        }
    }

    #[test]
    fn who_hears_what() {
        let fm = Radio::tuned("PRC-152", "CAS net", 40.4e6, modulation::FM);
        assert!(fm.can_hear(40.4e6, modulation::FM));
        assert!(fm.can_hear(40.4e6 + 499.0, modulation::FM));
        assert!(!fm.can_hear(40.4e6 + 500.0, modulation::FM)); // strictly less than 500 Hz
        assert!(!fm.can_hear(40.4e6, modulation::AM)); // modulation must match on primary
        let mut g = Radio::tuned("ARC-210", "comm1", 251e6, modulation::AM);
        g.sec_freq = 243e6;
        assert!(g.can_hear(243e6, modulation::FM)); // guard ignores modulation
        assert!(!Radio::default().can_hear(1.0, modulation::DISABLED));
        assert!(!Radio::tuned("x", "y", 5_000.0, modulation::AM).can_hear(5_000.0, modulation::AM)); // below 10 kHz
        assert!(!fm.can_hear(40.4e6, 42)); // unknown modulation
    }

    #[test]
    fn encryption_rules() {
        let mut r = Radio::tuned("PRC-152", "x", 40.4e6, modulation::FM);
        let ri = |r: &Radio| RadioInfo::with_radios("", 0, std::slice::from_ref(r));
        let clear = FreqSeg { freq: 40.4e6, modulation: modulation::FM, enc_key: 0 };
        let key7 = FreqSeg { enc_key: 7, ..clear };
        assert_eq!(ri(&r).hearing_radio(&clear, false), Some(1));
        assert_eq!(ri(&r).hearing_radio(&key7, false), None);
        r.enc = true;
        r.enc_key = 7;
        assert_eq!(ri(&r).hearing_radio(&key7, false), Some(1));
        assert_eq!(ri(&r).hearing_radio(&clear, false), Some(1)); // clear voice still heard unless strict
        assert_eq!(ri(&r).hearing_radio(&clear, true), None);
    }

    #[test]
    fn control_message_shape_matches_protocol() {
        let ri = RadioInfo::with_radios("Arma", 7, &[Radio::tuned("PRC-152", "CAS", 40.4e6, modulation::FM)]);
        assert!(ri.is_valid());
        let mut c = SrsClientInfo::new(G, "VOODOO 21", coalition::BLUE, ri);
        c.position = Some(LatLng::rounded(41.987654321, 44.123456789, 600.0));
        let line = encode_line(&Envelope::sync(&c));
        assert_eq!(*line.last().unwrap(), b'\n');
        assert_eq!(line.iter().filter(|&&b| b == b'\n').count(), 1, "compact: no line breaks inside");
        let v: serde_json::Value = serde_json::from_slice(&line).unwrap();
        assert_eq!(v["MsgType"], 2);
        assert_eq!(v["Version"], CLIENT_VERSION);
        assert_eq!(v["Client"]["ClientGuid"], G);
        assert_eq!(v["Client"]["Coalition"], 2);
        assert_eq!(v["Client"]["RadioInfo"]["radios"].as_array().unwrap().len(), 11);
        assert_eq!(v["Client"]["RadioInfo"]["radios"][0]["modulation"], 3);
        assert_eq!(v["Client"]["RadioInfo"]["radios"][1]["freq"], 40.4e6);
        assert_eq!(v["Client"]["RadioInfo"]["radios"][1]["secFreq"], 1.0);
        assert_eq!(v["Client"]["LatLngPosition"]["lat"], 41.98765);
        assert!(v.get("Clients").is_none() && v["Client"].get("Gateway").is_none(), "absent members are omitted, not null");
        // UPDATE must not carry RadioInfo
        let u: serde_json::Value = serde_json::from_slice(&encode_line(&Envelope::update(&c))).unwrap();
        assert!(u["Client"].get("RadioInfo").is_none());
        // EAM
        let e: serde_json::Value = serde_json::from_slice(&encode_line(&Envelope::eam_password(&c, "blue"))).unwrap();
        assert_eq!(e["MsgType"], 7);
        assert_eq!(e["ExternalAWACSModePassword"], "blue");
    }

    #[test]
    fn decodes_the_protocol_example_and_ignores_junk() {
        let doc = r#"{"Client":{"ClientGuid":"ufYS_WlLVkmFPjqCgxz6GA","Name":"Test Pilot","Coalition":2,"AllowRecord":true,"Seat":1,"RadioInfo":{"ambient":{"abType":"FA18","vol":0.5},"iff":{"control":2,"mic":-1,"mode1":-1,"mode2":-1,"mode3":-1,"mode4":false,"status":0},"radios":[{"IntercomUnitId":0,"Model":"","Name":"","enc":false,"encKey":0,"freq":1,"modulation":2,"retransmit":false,"secFreq":1},{"IntercomUnitId":3,"Model":"arc210","Name":"comm1","enc":true,"encKey":7,"freq":251000000,"modulation":0,"retransmit":false,"secFreq":121500000}],"unit":"FA-18C_hornet","unitId":42},"LatLngPosition":{"alt":1234.56789,"lat":50.12346,"lng":-0.98765},"Gateway":false,"DISEntityId":123,"GatewayClient":false},"MsgType":2,"Version":"2.4.1.0","SomethingNew":1}"#;
        let e = decode_line(format!("{doc}\r").as_bytes()).unwrap();
        let c = e.client.unwrap();
        assert_eq!(c.name, "Test Pilot");
        assert_eq!(c.radio_info.as_ref().unwrap().radios[1].enc_key, 7);
        assert_eq!(c.radio_info.unwrap().unit_id, 42);
        assert_eq!(c.dis_entity_id, Some(123));
        assert!(decode_line(b"not json").is_none());
        assert!(decode_line(b"").is_none());
        assert!(decode_line(br#"{"MsgType":"two"}"#).is_none());
    }

    #[test]
    fn line_buffer_splits_and_joins() {
        let mut lb = LineBuf::default();
        assert!(lb.push(b"{\"a\":1}\n{\"b\"").len() == 1);
        let rest = lb.push(b":2}\n\n");
        assert_eq!(rest, vec![b"{\"b\":2}".to_vec(), vec![]]);
        let big = vec![b'x'; MAX_LINE + 10];
        assert!(lb.push(&big).is_empty());
        assert_eq!(lb.push(b"ok\n"), vec![b"ok".to_vec()], "an over-long line is dropped, not kept");
    }

    #[test]
    fn guids_and_versions() {
        let a = new_guid();
        let b = new_guid();
        assert_eq!(a.len(), 22);
        assert!(valid_guid(a.as_bytes()));
        assert_ne!(a, b);
        assert!(version_ok("1.9.0.0") && version_ok("2.4.1.0") && version_ok("2"));
        assert!(!version_ok("1.8.9.9") && !version_ok("") && !version_ok("1.x") && !version_ok("1.2.3.4.5"));
        assert!(version_ok(CLIENT_VERSION));
    }

    /// A tiny fake SRS server: answers SYNC, echoes pings, forwards voice to a listener on the
    /// same frequency. Checks the client's whole join sequence without a real server.
    #[test]
    fn joins_a_fake_server_and_exchanges_voice() {
        let tcp = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = tcp.local_addr().unwrap().port();
        let udp = UdpSocket::bind(("127.0.0.1", port)).unwrap();
        udp.set_read_timeout(Some(Duration::from_millis(100))).unwrap();
        let clients: Arc<Mutex<Vec<(String, RadioInfo)>>> = Arc::new(Mutex::new(vec![]));
        let seen_eam = Arc::new(AtomicBool::new(false));

        // control side
        {
            let clients = clients.clone();
            let seen_eam = seen_eam.clone();
            thread::spawn(move || {
                for s in tcp.incoming().take(2) {
                    let mut s = s.unwrap();
                    let clients = clients.clone();
                    let seen_eam = seen_eam.clone();
                    thread::spawn(move || {
                        let mut lb = LineBuf::default();
                        let mut buf = [0u8; 4096];
                        loop {
                            let n = match s.read(&mut buf) {
                                Ok(0) | Err(_) => break,
                                Ok(n) => n,
                            };
                            for line in lb.push(&buf[..n]) {
                                let e = decode_line(&line).unwrap();
                                assert!(version_ok(&e.version));
                                match e.msg_type {
                                    msg::SYNC | msg::RADIO_UPDATE => {
                                        let c = e.client.unwrap();
                                        clients.lock().unwrap().push((c.guid.clone(), c.radio_info.clone().unwrap()));
                                        let mut reply = Envelope::new(msg::SYNC, None);
                                        reply.clients = Some(vec![c]);
                                        s.write_all(&encode_line(&reply)).unwrap();
                                    }
                                    msg::EAM_PASSWORD => {
                                        seen_eam.store(e.eam_password.as_deref() == Some("blue"), Ordering::Relaxed);
                                    }
                                    _ => {}
                                }
                            }
                        }
                    });
                }
            });
        }
        // voice side: echo pings, forward voice to every other known endpoint that hears it
        {
            let clients = clients.clone();
            thread::spawn(move || {
                let mut endpoints: Vec<(String, SocketAddr)> = vec![];
                let mut buf = [0u8; 2048];
                let t0 = Instant::now();
                while t0.elapsed() < Duration::from_secs(10) {
                    if let Ok((n, from)) = udp.recv_from(&mut buf) {
                        match classify(&buf[..n]) {
                            Datagram::Ping(g) => {
                                if !endpoints.iter().any(|(e, _)| *e == g) {
                                    endpoints.push((g, from));
                                }
                                udp.send_to(&buf[..n], from).unwrap();
                            }
                            Datagram::Voice(p) => {
                                let cl = clients.lock().unwrap();
                                for (g, ep) in &endpoints {
                                    if *g == p.sender_guid {
                                        continue;
                                    }
                                    let hears = cl.iter().rev().find(|(cg, _)| cg == g).map(|(_, ri)| p.freqs.iter().any(|f| ri.hearing_radio(f, false).is_some())).unwrap_or(false);
                                    if hears {
                                        udp.send_to(&buf[..n], ep).unwrap();
                                    }
                                }
                            }
                            Datagram::Junk => {}
                        }
                    }
                }
            });
        }

        let net = |name: &str, freq: f64| SrsClientInfo::new(&new_guid(), name, coalition::BLUE, RadioInfo::with_radios("Arma", 0, &[Radio::tuned("PRC-152", "net", freq, modulation::FM)]));
        let jtac = SrsClient::connect(("127.0.0.1", port), net("VOODOO 21", 40.4e6), Some("blue")).unwrap();
        let pilot = SrsClient::connect(("127.0.0.1", port), net("HAWG 11", 40.4e6), None).unwrap();
        let wait = |c: &SrsClient| {
            let t = Instant::now();
            while !c.voice_ready() && t.elapsed() < Duration::from_secs(3) {
                thread::sleep(Duration::from_millis(20));
            }
            c.voice_ready()
        };
        assert!(wait(&jtac) && wait(&pilot), "both get the ping echo");
        assert!(jtac.send_voice(&[1, 2, 3, 4], &[1]).unwrap());
        let mut heard = None;
        let t = Instant::now();
        while heard.is_none() && t.elapsed() < Duration::from_secs(3) {
            if let Ok(Event::Voice(p)) = pilot.events.recv_timeout(Duration::from_millis(100)) {
                heard = Some(p);
            }
        }
        let p = heard.expect("pilot hears the JTAC on 40.400 FM");
        assert_eq!(p.audio, vec![1, 2, 3, 4]);
        assert_eq!(p.sender_guid, jtac.guid);
        assert_eq!(pilot.hearing_slot(&p), Some(1));
        assert!(seen_eam.load(Ordering::Relaxed), "EAM password sent");

        // the pilot retunes away: he no longer hears it
        pilot.update(|c| c.radio_info.as_mut().unwrap().radios[1].freq = 41.0e6).unwrap();
        thread::sleep(Duration::from_millis(300));
        while pilot.events.try_recv().is_ok() {}
        jtac.send_voice(&[9], &[1]).unwrap();
        let t = Instant::now();
        let mut got = false;
        while t.elapsed() < Duration::from_millis(600) {
            if let Ok(Event::Voice(_)) = pilot.events.recv_timeout(Duration::from_millis(100)) {
                got = true;
            }
        }
        assert!(!got, "retuned radio doesn't hear 40.400");
        // an empty or unusable slot list sends nothing
        assert!(!jtac.send_voice(&[1], &[5]).unwrap());
    }
}
