"""The voice side of the stack offline, chained over real UDP: the voice service's own messages (the
AI pilot's 9-line, calls and the drone's tasks) -> the DLL's pilot link (extension/examples/cas_harness,
the same CasLink the DLL runs) -> the pairs Arma's AI pilot and drone read, in SQF-VM; and back:
Arma's own event encoders (aicas_fnc_send / isr_fnc_send, in SQF-VM) -> the DLL -> the voice service's
UDP port -> the pilot and the drone.

    python3 -m unittest dev/stack/test_stack.py          (from the repo root)

Needs: cargo and SQF-VM ($SQFVM or dev/build_sqfvm.sh). What can't run here is the game itself.
"""
import json
import os
import queue
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
VM = os.environ.get("SQFVM") or shutil.which("sqfvm")
CARGO = shutil.which("cargo")

# what the Arma handler (bridge_init.sqf, ExtensionCallback) reads from each array: (fewest fields,
# types of the fields it takes with params / select). "n" number, "s" string, "b" bool, "a" array.
def free_port():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class Harness:
    """A DLL example run as a subprocess: what Arma would receive comes out as DLV lines."""
    def _read(self):
        for line in self.p.stdout:
            line = line.rstrip("\n")
            (self.dlv if line.startswith("DLV ") else self.replies).put(line)

    def ask(self, cmd):
        self.p.stdin.write(cmd + "\n")
        self.p.stdin.flush()
        return self.replies.get(timeout=10)

    def delivered(self, wait=0.4):
        time.sleep(wait)
        out = []
        while not self.dlv.empty():
            f, d = self.dlv.get()[4:].split("\t", 1)
            out.append((f, d))
        return out

    def close(self):
        try:
            self.ask("quit")
        except (OSError, queue.Empty):   # already gone: the kill below is all that's left
            pass
        self.p.kill()


def sqf_str(s):
    return '"' + s.replace('"', '""') + '"'





# every message Arma sends, keyed like its call site in bridge_init.sqf (dev/audit/contract.py
# checks those keys against the code), with values of the kind the game produces

def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


class CasHarness(Harness):
    """The DLL's AI-pilot link outside Arma."""
    def __init__(self, listen, voice_port):
        exe = os.path.join(ROOT, "extension", "target", "debug", "examples", "cas_harness")
        subprocess.run([CARGO, "build", "-q", "--example", "cas_harness"], cwd=os.path.join(ROOT, "extension"), check=True)
        self.p = subprocess.Popen([exe, str(listen), str(voice_port)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        self.dlv, self.replies = queue.Queue(), queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()
        assert self.replies.get(timeout=20).startswith("READY")


def sqf_pairs(arrays):
    """SQF pairs arrays ([[key, value], ...]) as Python dicts {key: (typeName, value as text)}."""
    body = "\n".join(f'diag_log ("R" + str ((call compile {sqf_str(d)}) apply {{ [_x select 0, typeName (_x select 1)] }}));' for d in arrays)
    with tempfile.TemporaryDirectory() as tmp:
        p = os.path.join(tmp, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=300)
    rows = re.findall(r"\[DIAG_LOG\] R(.*)", r.stdout + r.stderr)
    assert len(rows) == len(arrays), (r.stdout + r.stderr)[-2000:]
    return [dict(re.findall(r'\["([\w.]+)","(\w+)"\]', row)) for row in rows]


def arma_events(fn, src_file, events):
    """Arma's own event encoder (aicas_fnc_send / isr_fnc_send) on [ev, [[k, v]...]]: the JSON it sends."""
    src = read(os.path.join(ROOT, "arma", "ai_cas", src_file))
    js = "aicas_fnc_jsonStr" if fn == "aicas_fnc_send" else "isr_fnc_jsonStr"
    a = src.index(js + " = {"); jstr = src[a:src.index("};", a) + 2]
    a = src.index(fn + " = {"); send = src[a:src.index("\n};", a) + 3]
    send = re.sub(r'(private _r = )?"bridge" callExtension \["cas_send", \[(.*)\]\];', r'diag_log ("J" + (\2));', send)
    send = re.sub(r'if \(\(_r select 0\) != "ok"\).*\n', "", send)
    send = re.sub(r'\n\s*(\["EVENT"|diag_log text).*\n', "\n", send)
    body = "aicas_fnc_sig = { 0.8 };\n" + jstr + "\n" + send + "\n" + "\n".join(f"[{json.dumps(ev)}, {kv}] call {fn};" for ev, kv in events)
    with tempfile.TemporaryDirectory() as tmp:
        p = os.path.join(tmp, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=300)
    rows = re.findall(r"\[DIAG_LOG\] J(.*)", r.stdout + r.stderr)
    assert len(rows) == len(events), (r.stdout + r.stderr)[-2000:]
    return rows


def arma_cases(src_file, start):
    s = read(os.path.join(ROOT, "arma", "ai_cas", src_file))
    a = s.index(start)
    return set(re.findall(r'case "(\w+)"', s[a:s.index("\n};", a)]))


@unittest.skipUnless(VM and CARGO, "needs SQF-VM and cargo")
class VoiceLink(unittest.TestCase):
    """voice service -> DLL (cas link) -> Arma's AI pilot and drone, and back."""
    def setUp(self):
        sys.path.insert(0, os.path.join(ROOT, "voice"))
        import brain
        import isr
        self.brain, self.isr = brain, isr
        self.port = free_port()
        self.voice = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.voice.bind(("127.0.0.1", 0))
        self.voice.settimeout(2)
        self.addCleanup(self.voice.close)
        self.h = CasHarness(self.port, self.voice.getsockname()[1])
        self.addCleanup(self.h.close)
        self.out = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.addCleanup(self.out.close)

    def to_arma(self, msgs):
        for m in msgs:
            self.out.sendto(json.dumps(m).encode(), ("127.0.0.1", self.port))   # as voice/service.py does
        return self.h.delivered()

    def test_what_the_voice_says_arma_understands(self):
        p = self.brain.Pilot("Hog 11", "Anvil", 0, coaching=0, variety=False)
        sends = [m for a, m in p.event("station", {"until": "1420"}) if a == "send"]   # as the service: Arma's clock checks him in
        for call in [("Hog 11, Anvil, nine-line follows, IP Alpha, heading 270, offset left, 6.2, 2100 feet, "
                      "truck in the open, grid 38T LM 123 456, laser 1688, friendlies south 800, egress north, ordnance guns"),
                     "readback correct"]:
            sends += [m for a, m in p.hear(call) if a == "send"]
        p.event("in", {})
        for call in ["cleared hot", "abort abort abort", "continue dry", "hold", "rtb"]:
            sends += [m for a, m in p.hear(call) if a == "send"]
        for words in ["launch", "orbit grid 38T LM 123 456, 800 meters, angels 5", "eyes on grid 38T LM 123 456",
                      "track", "sparkle", "snake", "stop", "bda", "rtb"]:
            t, _ = self.isr.parse(words)
            self.assertIsNotNone(t, words)
            sends.append(t)
        kinds = {m["t"] for m in sends}
        self.assertTrue({"cas_task", "cas_cmd", "isr_task"} <= kinds, kinds)
        dlv = self.to_arma(sends)
        self.assertEqual(len(dlv), len(sends), "the DLL dropped some of the voice's messages")
        pairs = sqf_pairs([d for _, d in dlv])
        cas_cmds = arma_cases("ai_cas_init.sqf", 'case "cas_cmd": {')
        isr_cmds = arma_cases("ai_cas_isr.sqf", "isr_fnc_onTask = {")
        for (f, _), m, kv in zip(dlv, sends, pairs):
            self.assertEqual(f, m["t"])
            if f == "cas_cmd":
                self.assertIn(m["cmd"], cas_cmds, f"Arma's pilot has no case for cmd {m['cmd']}")
            if f == "isr_task":
                self.assertIn(m["cmd"], isr_cmds, f"Arma's drone has no case for cmd {m['cmd']}")
            if f == "cas_task":
                # the fields Arma's attack reads, there and in the type it expects
                for k, ty in [("hdg", "SCALAR"), ("dist_nm", "SCALAR"), ("grid.digits", "STRING"), ("mark.type", "STRING"),
                              ("mark.code", "SCALAR"), ("egress", "STRING"), ("ord", "STRING"), ("ip.name", "STRING")]:
                    self.assertEqual(kv.get(k), ty, f"cas_task {k}: {kv}")
            if m.get("cmd") == "orbit":
                self.assertEqual((kv.get("radius"), kv.get("alt"), kv.get("grid.digits")), ("SCALAR", "SCALAR", "STRING"), kv)

    def test_what_arma_says_the_voice_understands(self):
        src = "\n".join(read(os.path.join(ROOT, "arma", "ai_cas", f)) for f in ("ai_cas_init.sqf", "ai_cas_isr.sqf"))
        sample = {"why": '"no CAS weapons unlocked yet"', "what": '"truck"', "model": '"Greyhawk"', "kind": '"lgb"', "from": '"south"',
                  "reason": '"lost"', "color": '"red"', "class": '"O_Truck_02_F"', "cmd": '"orbit"', "until": '"14:20"', "now": '"14:00"',
                  "where": '"north"', "grid": '"123456"', "bear": "135", "desc": '"two trucks"'}
        def events(fn):
            out = []
            for m in re.finditer(r'\[\s*"(\w+)"\s*,\s*\[(\[.*?\])\]\s*\]\s*call ' + fn, src):
                keys = re.findall(r'\[\s*"(\w+)"\s*,', m.group(2))
                out.append((m.group(1), "[" + ", ".join(f'["{k}", {sample.get(k, "3")}]' for k in keys) + "]"))
            for ev in re.findall(r'\[\s*"(\w+)"\s*(?:,\s*\[\s*\])?\s*\]\s*call ' + fn, src):
                out.append((ev, "[]"))
            return out
        pilot_ev, drone_ev = events("aicas_fnc_send"), events("isr_fnc_send")
        self.assertGreaterEqual(len({e for e, _ in pilot_ev}), 15)
        self.assertGreaterEqual(len({e for e, _ in drone_ev}), 8)
        ignored = []
        for fn, f, evs in (("aicas_fnc_send", "ai_cas_init.sqf", pilot_ev), ("isr_fnc_send", "ai_cas_isr.sqf", drone_ev)):
            for (ev, _), j in zip(evs, arma_events(fn, f, evs)):
                self.assertEqual(self.h.ask("send " + j), "SENT ok", f"the DLL refused Arma's {ev}: {j}")
                got = json.loads(self.voice.recv(65536))        # what voice/service.py's listener gets
                self.assertEqual(got["ev"], ev)
                self.assertIsInstance(got["data"], dict)
                if got["t"] == "cas_event":
                    p = self.brain.Pilot("Hog 11", "Anvil", 0, coaching=0, variety=False)
                    # as voice/service.py: the check-in waits for Arma's "station" (it carries the time on station);
                    # every other event comes during an attack: a 9-line read back, the jet inbound
                    if ev != "station":
                        p.event("station", {"until": "1420"})
                        p.hear("Hog 11, Anvil, nine-line follows, IP Alpha, heading 270, offset left, 6.2, 2100 feet, "
                               "truck in the open, grid 38T LM 123 456, laser 1688, friendlies south 800, egress north")
                        p.hear("readback correct")
                        if ev == "defend_over":
                            p.event("defending", {"from": "south"})
                    betty = len(p.betty_q)
                    acts = p.event(got["ev"], got["data"])
                    # a reaction is something said, logged or sent, or a cockpit warning queued (low_alt's is)
                    if not any(a in ("say", "log", "send") for a, _ in acts) and len(p.betty_q) == betty:
                        ignored.append(ev)
                else:
                    self.assertIsNotNone(self.isr.event_words(got["ev"], got["data"]), f"the drone has nothing to say for {ev}")
        self.assertEqual(sorted(set(ignored)), [], "Arma events the pilot did nothing with, mid-attack")


if __name__ == "__main__":
    unittest.main()
