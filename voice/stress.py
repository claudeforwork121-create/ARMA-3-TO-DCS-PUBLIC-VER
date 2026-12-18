"""How stressed the AI pilot is right now, 0 (calm) to 1 (panic).

Events push it up (a missile launch to the top, taking fire most of the way, a run partway); it holds while
the danger lasts and then eases back down over about a minute, so he doesn't snap from panic to calm.
Standard library only.
"""
import math
import time

# event -> (level, seconds held at that level before it starts easing off)
SPIKES = {
    "defending": (1.0, 12.0),
    "lost": (1.0, 30.0),
    "hit": (1.0, 15.0),
    "taking_fire": (0.8, 6.0),
    "low_alt": (0.6, 3.0),
    "bingo": (0.45, 10.0),
    "no_spot": (0.45, 4.0),
    "ten_seconds": (0.4, 6.0),
    "defend_over": (0.75, 2.0),
}
# what the pilot is doing sets a floor
PHASE = {"INBOUND": 0.2, "IN_CALLED": 0.3, "CLEARED": 0.35}
TAU_S = 25.0        # easing-off time constant (about a minute to get back to calm)
DAMAGED_FLOOR = 0.3


class Stress:
    def __init__(self, clock=time.monotonic):
        self.clock = clock
        self.peak = 0.0
        self.hold_until = 0.0
        self.phase = None
        self.damaged = False

    def event(self, ev):
        if ev == "hit":
            self.damaged = True
        if ev == "defend_over":   # the missile's gone: down to wound-up, then easing off from there
            lvl, hold = SPIKES[ev]
            self.peak, self.hold_until = lvl, self.clock() + hold
            return
        if ev in SPIKES:
            lvl, hold = SPIKES[ev]
            now = self.clock()
            if lvl >= self.level():
                self.peak = lvl
                self.hold_until = now + hold
            else:  # a smaller event during a bigger one just keeps it up a little longer
                self.hold_until = max(self.hold_until, now + hold * 0.5)

    def set_phase(self, state):
        self.phase = state

    def level(self):
        now = self.clock()
        if now <= self.hold_until:
            v = self.peak
        else:
            v = self.peak * math.exp(-(now - self.hold_until) / TAU_S)
        floor = PHASE.get(self.phase, 0.0)
        if self.damaged:
            floor = max(floor, DAMAGED_FLOOR)
        return round(max(v, floor), 3)
