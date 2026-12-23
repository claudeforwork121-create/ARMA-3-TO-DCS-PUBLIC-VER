"""SRS (Simple Radio Standalone) client for the voice service: radio step R2 (docs/design/radio-srs.md).

The same protocol as core/src/srs.rs, in plain Python (stdlib only), written from SRS's
PROTOCOL.md (ciribob/DCS-SimpleRadioStandalone, read at db2a8b1); no SRS code copied.

  Client(host, port, name, radios, coalition, eam_password)   joins, keeps the voice path alive
  client.send_voice(opus_frame, slots)                         one 40 ms frame on radio slot(s)
  client.events  (queue)                                       ("voice", VoicePacket) / ("control", dict) / ("ready", None) / ("gone", None)

SRSRadio (bottom) wraps it for the AI pilot: speak() sends rendered audio, and whole received
transmissions come back as 16 kHz audio for Whisper.
"""
import base64
import json
import os
import queue
import socket
import struct
import threading
import time
from dataclasses import dataclass, field
from typing import List, Optional

CLIENT_VERSION = "2.1.0.0"
DEFAULT_PORT = 5002
GUID_LEN = 22
TRAILER = 57
MIN_VOICE = 73
PING_EVERY = 15.0
SILENCE_TIMEOUT = 42.0

SYNC, RADIO_UPDATE, EAM_PASSWORD = 2, 3, 7
AM, FM, INTERCOM, DISABLED = 0, 1, 2, 3
BLUE = 2
MODULATIONS = {"AM": AM, "FM": FM}


def new_guid() -> str:
    return base64.urlsafe_b64encode(os.urandom(16)).decode().rstrip("=")


def valid_guid(b: bytes) -> bool:
    return len(b) == GUID_LEN and all(33 <= c < 127 for c in b)


def unused_radio() -> dict:
    return {"IntercomUnitId": 0, "Model": "", "Name": "", "enc": False, "encKey": 0, "freq": 1, "modulation": DISABLED, "retransmit": False, "secFreq": 1}


def radio(model: str, name: str, freq_hz: float, modulation: int) -> dict:
    r = unused_radio()
    r.update({"Model": model[:32], "Name": name[:32], "freq": freq_hz, "modulation": modulation})
    return r


def radio_info(radios: List[dict], unit: str = "Arma", unit_id: int = 0) -> dict:
    slots = [unused_radio()] + list(radios[:10])
    slots += [unused_radio() for _ in range(11 - len(slots))]
    return {"ambient": {"abType": "", "vol": 0.0}, "iff": {"control": 2, "mic": -1, "mode1": -1, "mode2": -1, "mode3": -1, "mode4": False, "status": 0},
            "radios": slots, "unit": unit, "unitId": unit_id}


def can_hear(r: dict, freq: float, mod: int) -> bool:
    """PROTOCOL.md 5.3: primary within 500 Hz, above 10 kHz, same modulation; guard ignores modulation."""
    if r.get("modulation") == DISABLED or mod > 7 or r.get("modulation", DISABLED) > 7:
        return False
    primary = r["freq"] > 10_000 and abs(r["freq"] - freq) < 500 and r["modulation"] == mod
    guard = r.get("secFreq", 1) > 10_000 and abs(r.get("secFreq", 1) - freq) < 500
    return primary or guard


def line(msg_type: int, client: Optional[dict] = None, **extra) -> bytes:
    env = {"MsgType": msg_type, "Version": CLIENT_VERSION}
    if client is not None:
        env["Client"] = client
    env.update(extra)
    return json.dumps(env, separators=(",", ":")).encode() + b"\n"


@dataclass
class VoicePacket:
    audio: bytes
    freqs: List[tuple] = field(default_factory=list)     # [(freq_hz, modulation, enc_key)]
    unit_id: int = 0
    packet_number: int = 0
    retransmissions: int = 0
    tx_guid: str = ""
    sender_guid: str = ""

    def encode(self) -> bytes:
        if not self.freqs:
            raise ValueError("a voice packet needs a frequency")
        flen = 10 * len(self.freqs)
        total = 6 + len(self.audio) + flen + TRAILER
        out = struct.pack("<HHH", total, len(self.audio), flen) + self.audio
        for f, m, k in self.freqs:
            out += struct.pack("<dBB", f, m, k)
        out += struct.pack("<IQB", self.unit_id, self.packet_number, self.retransmissions)
        return out + self.tx_guid.encode() + self.sender_guid.encode()


def classify(d: bytes):
    """("ping", guid) / ("voice", VoicePacket) / ("junk", None)"""
    if len(d) == GUID_LEN:
        return ("ping", d.decode()) if valid_guid(d) else ("junk", None)
    if len(d) < MIN_VOICE:
        return ("junk", None)
    alen, flen = struct.unpack_from("<HH", d, 2)
    if flen == 0 or flen % 10 or 6 + alen + flen + TRAILER != len(d):
        return ("junk", None)
    p = 6 + alen
    freqs = []
    for _ in range(flen // 10):
        f, m, k = struct.unpack_from("<dBB", d, p)
        if f != f or f in (float("inf"), float("-inf")):
            return ("junk", None)
        freqs.append((f, m, k))
        p += 10
    uid, pn, rc = struct.unpack_from("<IQB", d, p)
    tx, snd = d[p + 13:p + 35], d[p + 35:p + 57]
    if not (valid_guid(tx) and valid_guid(snd)):
        return ("junk", None)
    return ("voice", VoicePacket(d[6:6 + alen], freqs, uid, pn, rc, tx.decode(), snd.decode()))


class Client:
    def __init__(self, host: str, port: int, name: str, radios: List[dict], coalition: int = BLUE,
                 eam_password: Optional[str] = None, unit_id: int = 0):
        self.guid = new_guid()
        self.server = (socket.gethostbyname(host), port)
        self.info = {"ClientGuid": self.guid, "Name": name, "Coalition": coalition, "AllowRecord": False,
                     "RadioInfo": radio_info(radios, unit_id=unit_id)}
        self.events: "queue.Queue" = queue.Queue()
        self.ready = threading.Event()
        self._stop = threading.Event()
        self._pn = 0
        self._lock = threading.Lock()
        self.tcp = socket.create_connection(self.server, timeout=5)
        self.tcp.settimeout(0.25)
        self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.udp.bind(("0.0.0.0", 0))
        self.udp.settimeout(0.25)
        self._send(line(SYNC, self.info))
        if eam_password:
            c = {k: v for k, v in self.info.items() if k != "RadioInfo"}
            self._send(line(EAM_PASSWORD, c, ExternalAWACSModePassword=eam_password))
        threading.Thread(target=self._tcp_loop, daemon=True).start()
        threading.Thread(target=self._udp_loop, daemon=True).start()

    def _send(self, b: bytes):
        with self._lock:
            self.tcp.sendall(b)

    def _tcp_loop(self):
        buf = b""
        while not self._stop.is_set():
            try:
                d = self.tcp.recv(8192)
            except socket.timeout:
                continue
            except OSError:
                d = b""
            if not d:
                self.events.put(("gone", None))
                return
            buf += d
            while b"\n" in buf:
                ln, buf = buf.split(b"\n", 1)
                try:
                    self.events.put(("control", json.loads(ln)))
                except ValueError:
                    pass
            if len(buf) > 1 << 20:
                buf = b""

    def _udp_loop(self):
        last_ping = 0.0
        heard = time.time()
        while not self._stop.is_set():
            now = time.time()
            if now - last_ping >= PING_EVERY:
                self.udp.sendto(self.guid.encode(), self.server)
                last_ping = now
            if now - heard >= SILENCE_TIMEOUT:
                self.ready.clear()
                heard, last_ping = now, 0.0
            try:
                d, frm = self.udp.recvfrom(65536)
            except socket.timeout:
                continue
            except OSError:
                return
            if frm[0] != self.server[0]:
                continue
            heard = time.time()
            kind, x = classify(d)
            if kind == "ping" and not self.ready.is_set():
                self.ready.set()
                self.events.put(("ready", None))
            elif kind == "voice" and x.sender_guid != self.guid:
                self.events.put(("voice", x))

    def send_voice(self, opus_frame: bytes, slots=(1,)) -> bool:
        if not self.ready.is_set():
            return False
        ri = self.info["RadioInfo"]
        freqs = [(ri["radios"][s]["freq"], ri["radios"][s]["modulation"], ri["radios"][s]["encKey"] if ri["radios"][s]["enc"] else 0)
                 for s in slots if 0 < s < 11 and ri["radios"][s]["modulation"] != DISABLED and ri["radios"][s]["freq"] > 10_000]
        if not freqs:
            return False
        self._pn += 1
        self.udp.sendto(VoicePacket(opus_frame, freqs, ri["unitId"], self._pn, 0, self.guid, self.guid).encode(), self.server)
        return True

    def hears(self, p: VoicePacket) -> bool:
        return any(can_hear(r, f, m) for r in self.info["RadioInfo"]["radios"][1:] for f, m, _ in p.freqs)

    def retune(self, slot: int, freq_hz: float, modulation: int):
        self.info["RadioInfo"]["radios"][slot]["freq"] = freq_hz
        self.info["RadioInfo"]["radios"][slot]["modulation"] = modulation
        self._send(line(RADIO_UPDATE, self.info))

    def close(self):
        self._stop.set()
        for s in (self.tcp, self.udp):
            try:
                s.close()
            except OSError:
                pass


# ------------------------------------------------------------------ the AI pilot's radio

def to_pcm16_16k(samples, rate: int) -> List[int]:
    """float samples (-1..1) at any rate -> 16 kHz 16-bit ints (linear resampling; speech only)."""
    n = len(samples)
    if n == 0:
        return []
    out_n = int(n * 16000 / rate)
    out = []
    for i in range(out_n):
        x = i * rate / 16000
        j = int(x)
        f = x - j
        a = float(samples[j])
        b = float(samples[j + 1]) if j + 1 < n else a
        v = a + (b - a) * f
        out.append(max(-32768, min(32767, int(v * 32767))))
    return out


class SRSRadio:
    """One radio on one frequency for the AI pilot (or the drone operator).

    speak(samples, rate): sends the rendered voice as 40 ms Opus frames, at real-time pace.
    Whole transmissions heard on that frequency (anyone else keying up) go to on_transmission(audio)
    as 16 kHz float samples, once the sender has been quiet for `gap` seconds."""

    def __init__(self, host: str, port: int, name: str, freq_hz: float, modulation: int,
                 eam_password: Optional[str] = None, on_transmission=None, gap: float = 0.5):
        import opus   # noqa: WPS433 (libopus via ctypes)
        self.enc = opus.Encoder()
        self.opus = opus
        self.client = Client(host, port, name, [radio("PRC-117F" if modulation == FM else "ARC-210", name, freq_hz, modulation)],
                             eam_password=eam_password)
        self.on_transmission = on_transmission
        self.gap = gap
        self.talking = threading.Event()
        self._rx = {}          # tx guid -> [decoder, samples, last heard]
        threading.Thread(target=self._listen, daemon=True).start()

    def speak(self, samples, rate: int) -> bool:
        if not self.client.ready.wait(3):
            print("  (SRS: voice path not ready; is the SRS server reachable?)")
            return False
        pcm = to_pcm16_16k(samples, rate)
        pcm += [0] * (-len(pcm) % self.opus.FRAME)
        self.talking.set()
        try:
            t0 = time.time()
            for k in range(0, len(pcm), self.opus.FRAME):
                self.client.send_voice(self.enc.encode(pcm[k:k + self.opus.FRAME]))
                # real-time pace, as the protocol requires: frame k goes out at t0 + k * 40 ms
                wait = t0 + (k // self.opus.FRAME + 1) * 0.04 - time.time()
                if wait > 0:
                    time.sleep(wait)
        finally:
            self.talking.clear()
        return True

    def _listen(self):
        while True:
            try:
                kind, x = self.client.events.get(timeout=0.1)
            except queue.Empty:
                kind, x = None, None
            now = time.time()
            if kind == "voice" and self.client.hears(x):
                st = self._rx.setdefault(x.tx_guid, [self.opus.Decoder(), [], now])
                st[1].extend(st[0].decode(x.audio))
                st[2] = now
            elif kind == "gone":
                print("  (SRS: server closed the connection)")
            for g in [g for g, st in self._rx.items() if now - st[2] > self.gap]:
                st = self._rx.pop(g)
                if self.on_transmission and len(st[1]) > 16000 * 0.3:
                    self.on_transmission([v / 32768.0 for v in st[1]])

    def close(self):
        self.client.close()
