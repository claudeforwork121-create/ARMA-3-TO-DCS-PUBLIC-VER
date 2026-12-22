"""Garbled radio calls and malformed Arma events must never raise in the pilot or the drone.
Short by default; FUZZ_ROUNDS=2000 python3 -m unittest tests.test_fuzz for a long run."""
import os, random, sys, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import brain, coach, isr  # noqa: E402

ROUNDS = int(os.environ.get("FUZZ_ROUNDS", "120"))
CALLS = ["Hog 11, Anvil, nine-line follows", "IP Alpha", "heading 270", "offset left", "six point two", "2100 feet",
         "truck in the open", "grid 38T LM 123 456", "laser 1688", "friendlies south 800", "egress north",
         "cleared hot", "continue dry", "abort abort abort", "readback correct", "say again", "stand by", "rtb",
         "hold", "type 2 control", "danger close", "shift left 50", "check fire", "negative", "affirm",
         "line 3 six point two", "nine line follows IP Bravo heading 090 offset right 4.5 1500 feet bunker "
         "grid 37T GL 9876 5432 mark laser 1511 friendlies north 600 egress west"]
JUNK = ["", " ", "...", "uh", "Hog", "1e999", "-1", "heading 999", "laser 0", "laser 99999", "six point",
        "\u00e9\u00e8", "\x00", "\n", "aaaa" * 200, "1" * 40, "heading -45"]
EVENTS = ["station", "in", "ten_seconds", "spot", "no_spot", "off", "defending", "defend_over", "hit", "taking_fire",
          "smoke", "low_alt", "bingo", "sensor", "captured", "unable", "impact", "nonsense", None, "", 5]
KEYS = ["agl", "bear", "color", "damaged", "desc", "engine", "grid", "los", "lost", "sig", "until", "where", "wrong"]
BAD = [None, "", "x", -1, 0, 1e300, -1e300, True, [], {}, [1, 2], "1688", 3.7]


class Fuzz(unittest.TestCase):
    def test_pilot_never_raises(self):
        rnd = random.Random(11)
        t = [0.0]
        for run in range(ROUNDS):
            p = brain.Pilot("Hog 11", "Anvil", rnd.choice([0, 1, 2]), coaching=rnd.choice([0, 1]),
                            variety=rnd.choice([False, True]), seed=run, clock=lambda: t[0])
            p.start()
            for _ in range(60):
                t[0] += rnd.choice([0.1, 1, 5, 30, 120])
                r = rnd.random()
                if r < 0.6:
                    text = rnd.choice(CALLS + JUNK) if rnd.random() < 0.7 else ", ".join(rnd.choice(CALLS + JUNK) for _ in range(4))
                    p.hear(text)
                elif r < 0.9:
                    data = rnd.choice([None, "str", 3, [], {k: rnd.choice(BAD) for k in rnd.sample(KEYS, rnd.randint(0, len(KEYS)))}])
                    p.event(rnd.choice(EVENTS), data)
                p.tick()

    def test_drone_never_raises(self):
        rnd = random.Random(12)
        words = ["eye on", "zoom in", "follow", "the truck", "grid 38T LM 123 456", "laser", "sparkle", "stop",
                 "orbit", "500 meters", "what do you see", "1688", "", "\u00e9", "9" * 50, "zoom 1e300"]
        for _ in range(ROUNDS * 40):
            isr.parse(coach.clean(" ".join(rnd.choice(words) for _ in range(rnd.randint(1, 6)))))
            data = rnd.choice([None, "str", 3, [], {k: rnd.choice(BAD) for k in ["what", "until", "model", "range_km", "off"]}])
            isr.event_words(rnd.choice(["up", "on_station", "tracking", "sparkle", "bda", "rtb", "", None, 5]), data)
