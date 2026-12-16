#!/usr/bin/env python3
"""Checks arma/progression/prog_catalog.sqf: reads the real SQF catalog and runs the same
first-match tier rules as PROG_fnc_classify against typical real-world item names.

    python3 -m unittest test_progression
"""
import os
import re
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
CATALOG = os.path.join(HERE, "..", "arma", "progression", "prog_catalog.sqf")


def parse_sqf_literal(text):
    """Tiny parser for the catalog: strings, numbers, true/false, [arrays], createHashMapFromArray [...]."""
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    pos = 0

    def ws():
        nonlocal pos
        while pos < len(text) and text[pos] in " \t\r\n":
            pos += 1

    def val():
        nonlocal pos
        ws()
        if text.startswith("createHashMapFromArray", pos):
            pos += len("createHashMapFromArray")
            return dict((k, v) for k, v in val())
        c = text[pos]
        if c == "[":
            pos += 1
            out = []
            ws()
            if text[pos] == "]":
                pos += 1
                return out
            while True:
                out.append(val())
                ws()
                if text[pos] == ",":
                    pos += 1
                    continue
                if text[pos] == "]":
                    pos += 1
                    return out
                raise ValueError("bad array at %d: %r" % (pos, text[pos:pos + 30]))
        if c == '"':
            end = pos + 1
            while True:
                if text[end] == '"':
                    if end + 1 < len(text) and text[end + 1] == '"':
                        end += 2
                        continue
                    break
                end += 1
            s = text[pos + 1:end].replace('""', '"')
            pos = end + 1
            return s
        m = re.compile(r"-?\d+(\.\d+)?").match(text, pos)
        if m:
            pos = m.end()
            return float(m.group()) if m.group(1) else int(m.group())
        for word, v in (("true", True), ("false", False)):
            if text.startswith(word, pos):
                pos += len(word)
                return v
        raise ValueError("unexpected %r at %d" % (text[pos:pos + 30], pos))

    result = val()
    ws()
    assert pos == len(text), "trailing text at %d" % pos
    return result


def load():
    with open(CATALOG, encoding="utf-8") as f:
        return parse_sqf_literal(f.read())


def tier(cat, category, name):
    """Same logic as PROG_fnc_classify for one category: first matching rule wins, else default."""
    for c in cat["categories"]:
        if c[0] == category:
            text = name.lower()
            for t, kws in c[5]:
                if any(k.lower() in text for k in kws):
                    return t
            return c[4]
    raise KeyError(category)


class TestCatalog(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.cat = load()

    def test_structure(self):
        cat = self.cat
        ids = [c[0] for c in cat["categories"]]
        self.assertEqual(len(ids), len(set(ids)))
        for c in cat["categories"]:
            cid, name, match, mx, default, rules = c
            self.assertTrue(0 <= default <= mx <= 4, cid)
            tiers = [r[0] for r in rules]
            self.assertEqual(tiers, sorted(tiers, reverse=True), "%s rules must go from high tier to low" % cid)
            self.assertTrue(all(0 <= t <= mx for t in tiers), cid)
        valid = set("cat:" + i for i in ids) | set(cat["parts"]) | set(cat["specials"])
        for typ, entries in cat["tables"].items():
            for e in entries:
                self.assertIn(e, valid, "table %s: %s" % (typ, e))
        for e in cat["fallback"]:
            self.assertIn(e, valid)
        for aid, (name, parts, ability) in cat["assets"].items():
            for p in parts:
                self.assertEqual(cat["parts"][p][1], aid)
        self.assertEqual(len(cat["tube_quality"]), 5)

    def test_every_part_reachable(self):
        given = set(e for entries in self.cat["tables"].values() for e in entries)
        for p in self.cat["parts"]:
            self.assertIn(p, given, "part %s is in no objective table" % p)
        for s in self.cat["specials"]:
            self.assertIn(s, given, "special %s is in no objective table" % s)

    def test_rifles(self):
        cases = {
            "M4A1 rhs_weap_m4a1": 0, "M16A4 rhs_weap_m16a4": 0, "M249 PIP rhs_weap_m249_pip_L": 0, "M240B rhs_weap_m240B": 0,
            "M4A1 Block II rhs_weap_m4a1_blockII": 3, "Mk18 Mod 1": 3, "HK416 D10": 3, "Mk 17 SCAR-H": 3, "M110 SASS": 3,
            "M27 IAR": 2, "M38 SDMR": 2,
            "MCX Rattler .300 BLK": 4, "XM7 NGSW-R": 4, "LVOA-C": 4,
            "AK-74M rhs_weap_ak74m": 2,  # red weapons: middle by default
        }
        for name, want in cases.items():
            self.assertEqual(tier(self.cat, "primary", name), want, name)

    def test_nods(self):
        cases = {"AN/PVS-7B": 0, "AN/PVS-14": 1, "AN/PVS-15": 2, "AN/PSQ-20": 2, "AN/PVS-31A": 3, "ENVG-B": 3,
                 "L3 GPNVG-18": 4, "IVAS": 4, "NV Goggles (Brown)": 1}
        for name, want in cases.items():
            self.assertEqual(tier(self.cat, "nvg", name), want, name)

    def test_attachments(self):
        self.assertEqual(tier(self.cat, "optic", "M68 CCO"), 0)
        self.assertEqual(tier(self.cat, "optic", "M150 RCO (ACOG)"), 0)
        self.assertEqual(tier(self.cat, "optic", "EOTech 553"), 1)
        self.assertEqual(tier(self.cat, "optic", "EOTech EXPS3"), 2)
        self.assertEqual(tier(self.cat, "optic", "Vortex Razor HD Gen III 1-10x"), 3)
        self.assertEqual(tier(self.cat, "optic", "AN/PAS-13 thermal sight"), 4)
        self.assertEqual(tier(self.cat, "rail", "AN/PEQ-15"), 0)
        self.assertEqual(tier(self.cat, "rail", "SureFire M600"), 2)
        self.assertEqual(tier(self.cat, "rail", "AN/PEQ-16"), 3)
        self.assertEqual(tier(self.cat, "rail", "B.E. Meyers MAWL-C1"), 4)
        self.assertEqual(tier(self.cat, "muzzle", "Flash hider (birdcage)"), 0)
        self.assertEqual(tier(self.cat, "muzzle", "Sound suppressor 5.56"), 2)
        self.assertEqual(tier(self.cat, "muzzle", "SureFire SOCOM556-RC2"), 4)
        self.assertEqual(tier(self.cat, "muzzle", "Rotex-V 7.62"), 3)

    def test_gear(self):
        self.assertEqual(tier(self.cat, "uniform", "Army Combat Uniform (OCP)"), 0)
        self.assertEqual(tier(self.cat, "uniform", "Crye G3 Combat Shirt"), 2)
        self.assertEqual(tier(self.cat, "vest", "IOTV Gen III"), 0)
        self.assertEqual(tier(self.cat, "vest", "Crye JPC 2.0"), 3)
        self.assertEqual(tier(self.cat, "helmet", "IHPS Helmet"), 0)
        self.assertEqual(tier(self.cat, "helmet", "Ops-Core FAST SF"), 3)
        self.assertEqual(tier(self.cat, "radio", "acre_prc343"), 0)
        self.assertEqual(tier(self.cat, "radio", "acre_prc117f"), 3)
        self.assertEqual(tier(self.cat, "electronics", "ace_vector"), 1)
        self.assertEqual(tier(self.cat, "vest", "SPCS Soldier Plate Carrier"), 0)   # not caught by the tier-3 carrier rule
        self.assertEqual(tier(self.cat, "electronics", "laserdesignator"), 0)       # the JTAC starts with a designator
        self.assertEqual(tier(self.cat, "electronics", "b_uavterminal"), 2)

    def test_other_weapons(self):
        self.assertEqual(tier(self.cat, "primary", "rhs_weap_m4a1_blockII_KAC"), 3)
        self.assertEqual(tier(self.cat, "handgun", "M17 rhsusf_weap_m17"), 0)
        self.assertEqual(tier(self.cat, "handgun", "Glock 19"), 2)
        self.assertEqual(tier(self.cat, "launcher", "M136 (AT4)"), 0)
        self.assertEqual(tier(self.cat, "launcher", "FGM-148 Javelin"), 3)
        self.assertEqual(tier(self.cat, "launcher", "RPG-7V2"), 2)

    def test_reward_count(self):
        """Enough rewards that maxing everything takes a long campaign."""
        levels = sum(c[3] for c in self.cat["categories"])
        self.assertGreaterEqual(levels + len(self.cat["parts"]) + len(self.cat["specials"]), 40)


if __name__ == "__main__":
    unittest.main()
