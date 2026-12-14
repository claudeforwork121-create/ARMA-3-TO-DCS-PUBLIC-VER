"""DCS <-> Arma coordinate transform (Python side).

Pipeline (design doc section 4):
    DCS -> Arma:  lat/lon --UTM--> E,N --(- origin)--> u,v --affine--> Arma x,y
    Arma -> DCS:  Arma x,y --inverse affine--> u,v --(+ origin)--> E,N --UTM^-1--> lat/lon

Pure Python, no dependencies. The Rust extension (core/src/transform.rs) implements
exactly the same math and reads the same transform.json.

UTM uses the Krueger series to third order in n (sub-millimetre inside a zone).
"""
from __future__ import annotations

import json
import math
from dataclasses import dataclass, field
from typing import List, Optional, Sequence, Tuple

# ---------------------------------------------------------------- WGS-84 / UTM
_A = 6378137.0
_F = 1 / 298.257223563
_K0 = 0.9996
_E0 = 500000.0
_N = _F / (2 - _F)
_AA = _A / (1 + _N) * (1 + _N ** 2 / 4 + _N ** 4 / 64)
_ALPHA = (
    _N / 2 - 2 * _N ** 2 / 3 + 5 * _N ** 3 / 16,
    13 * _N ** 2 / 48 - 3 * _N ** 3 / 5,
    61 * _N ** 3 / 240,
)
_BETA = (
    _N / 2 - 2 * _N ** 2 / 3 + 37 * _N ** 3 / 96,
    _N ** 2 / 48 + _N ** 3 / 15,
    17 * _N ** 3 / 480,
)
_DELTA = (
    2 * _N - 2 * _N ** 2 / 3 - 2 * _N ** 3,
    7 * _N ** 2 / 3 - 8 * _N ** 3 / 5,
    56 * _N ** 3 / 15,
)
_C = 2 * math.sqrt(_N) / (1 + _N)


def utm_zone_for(lon: float) -> int:
    return int((lon + 180) // 6) + 1


def _lon0(zone: int) -> float:
    return math.radians(zone * 6 - 183)


def ll_to_utm(lat: float, lon: float, zone: int, north: bool = True) -> Tuple[float, float]:
    """WGS-84 degrees -> (easting, northing) metres in the given zone."""
    phi = math.radians(lat)
    dl = math.radians(lon) - _lon0(zone)
    t = math.sinh(math.atanh(math.sin(phi)) - _C * math.atanh(_C * math.sin(phi)))
    xi_p = math.atan2(t, math.cos(dl))
    eta_p = math.atanh(math.sin(dl) / math.sqrt(1 + t * t))
    e = eta_p
    n = xi_p
    for j, a in enumerate(_ALPHA, start=1):
        e += a * math.cos(2 * j * xi_p) * math.sinh(2 * j * eta_p)
        n += a * math.sin(2 * j * xi_p) * math.cosh(2 * j * eta_p)
    easting = _E0 + _K0 * _AA * e
    northing = _K0 * _AA * n + (0.0 if north else 10000000.0)
    return easting, northing


def utm_to_ll(easting: float, northing: float, zone: int, north: bool = True) -> Tuple[float, float]:
    """(easting, northing) metres -> WGS-84 degrees."""
    xi = (northing - (0.0 if north else 10000000.0)) / (_K0 * _AA)
    eta = (easting - _E0) / (_K0 * _AA)
    xi_p, eta_p = xi, eta
    for j, b in enumerate(_BETA, start=1):
        xi_p -= b * math.sin(2 * j * xi) * math.cosh(2 * j * eta)
        eta_p -= b * math.cos(2 * j * xi) * math.sinh(2 * j * eta)
    chi = math.asin(math.sin(xi_p) / math.cosh(eta_p))
    phi = chi
    for j, d in enumerate(_DELTA, start=1):
        phi += d * math.sin(2 * j * chi)
    lam = _lon0(zone) + math.atan2(math.sinh(eta_p), math.cos(xi_p))
    return math.degrees(phi), math.degrees(lam)


# ---------------------------------------------------------------- linear algebra
def _solve3(m: List[List[float]], b: List[float]) -> List[float]:
    """Solve a 3x3 system by Gaussian elimination with partial pivoting."""
    a = [row[:] + [b[i]] for i, row in enumerate(m)]
    for c in range(3):
        p = max(range(c, 3), key=lambda r: abs(a[r][c]))
        if abs(a[p][c]) < 1e-12:
            raise ValueError("landmarks are degenerate (all in a line?)")
        a[c], a[p] = a[p], a[c]
        for r in range(c + 1, 3):
            k = a[r][c] / a[c][c]
            for cc in range(c, 4):
                a[r][cc] -= k * a[c][cc]
    x = [0.0, 0.0, 0.0]
    for r in (2, 1, 0):
        x[r] = (a[r][3] - sum(a[r][cc] * x[cc] for cc in range(r + 1, 3))) / a[r][r]
    return x


Affine = Tuple[Tuple[float, float, float], Tuple[float, float, float]]
IDENTITY: Affine = ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0))


def apply_affine(m: Affine, u: float, v: float) -> Tuple[float, float]:
    (a, b, c), (d, e, f) = m
    return a * u + b * v + c, d * u + e * v + f


def invert_affine(m: Affine) -> Affine:
    (a, b, c), (d, e, f) = m
    det = a * e - b * d
    if abs(det) < 1e-12:
        raise ValueError("affine matrix is singular")
    ia, ib, id_, ie = e / det, -b / det, -d / det, a / det
    return ((ia, ib, -(ia * c + ib * f)), (id_, ie, -(id_ * c + ie * f)))


def fit_affine(src: Sequence[Tuple[float, float]], dst: Sequence[Tuple[float, float]]) -> Affine:
    """6-parameter least-squares fit, dst = M * [u, v, 1]. Needs >= 3 non-collinear points."""
    if len(src) < 3:
        raise ValueError("affine fit needs at least 3 landmarks")
    m = [[0.0] * 3 for _ in range(3)]
    bx = [0.0] * 3
    by = [0.0] * 3
    for (u, v), (x, y) in zip(src, dst):
        row = (u, v, 1.0)
        for i in range(3):
            for j in range(3):
                m[i][j] += row[i] * row[j]
            bx[i] += row[i] * x
            by[i] += row[i] * y
    px = _solve3(m, bx)
    py = _solve3(m, by)
    return (tuple(px), tuple(py))  # type: ignore[return-value]


def fit_similarity(src: Sequence[Tuple[float, float]], dst: Sequence[Tuple[float, float]]) -> Affine:
    """4-parameter fit (uniform scale + rotation + shift). Needs >= 2 points."""
    n = len(src)
    if n < 2:
        raise ValueError("similarity fit needs at least 2 landmarks")
    mu = (sum(p[0] for p in src) / n, sum(p[1] for p in src) / n)
    mx = (sum(p[0] for p in dst) / n, sum(p[1] for p in dst) / n)
    sxx = sxy = ss = 0.0
    for (u, v), (x, y) in zip(src, dst):
        du, dv = u - mu[0], v - mu[1]
        dx, dy = x - mx[0], y - mx[1]
        sxx += du * dx + dv * dy
        sxy += du * dy - dv * dx
        ss += du * du + dv * dv
    if ss < 1e-9:
        raise ValueError("landmarks are all at the same point")
    a = sxx / ss
    b = sxy / ss
    # [x;y] = [[a,-b],[b,a]] [u;v] + t
    tx = mx[0] - (a * mu[0] - b * mu[1])
    ty = mx[1] - (b * mu[0] + a * mu[1])
    return ((a, -b, tx), (b, a, ty))


def fit_translation(src: Sequence[Tuple[float, float]], dst: Sequence[Tuple[float, float]]) -> Affine:
    n = len(src)
    if n < 1:
        raise ValueError("translation fit needs at least 1 landmark")
    tx = sum(d[0] - s[0] for s, d in zip(src, dst)) / n
    ty = sum(d[1] - s[1] for s, d in zip(src, dst)) / n
    return ((1.0, 0.0, tx), (0.0, 1.0, ty))


FITTERS = {"affine": (fit_affine, 3), "similarity": (fit_similarity, 2), "translation": (fit_translation, 1)}


# ---------------------------------------------------------------- the transform
@dataclass
class Transform:
    utm_zone: int
    origin_e: float
    origin_n: float
    north: bool = True
    model: str = "identity"
    affine: Affine = IDENTITY
    fit: dict = field(default_factory=dict)
    notes: str = ""

    def __post_init__(self) -> None:
        self._inv = invert_affine(self.affine)

    # DCS (lat/lon) -> Arma (x, y)
    def ll_to_local(self, lat: float, lon: float) -> Tuple[float, float]:
        e, n = ll_to_utm(lat, lon, self.utm_zone, self.north)
        return e - self.origin_e, n - self.origin_n

    def dcs_to_arma(self, lat: float, lon: float) -> Tuple[float, float]:
        u, v = self.ll_to_local(lat, lon)
        return apply_affine(self.affine, u, v)

    # Arma (x, y) -> DCS (lat/lon)
    def arma_to_dcs(self, x: float, y: float) -> Tuple[float, float]:
        u, v = apply_affine(self._inv, x, y)
        return utm_to_ll(u + self.origin_e, v + self.origin_n, self.utm_zone, self.north)

    def heading_dcs_to_arma(self, lat: float, lon: float, heading_deg: float) -> float:
        """Rotate a DCS true heading (degrees) into Arma's grid (same as the Rust core)."""
        x0, y0 = self.dcs_to_arma(lat, lon)
        h = math.radians(heading_deg)
        dlat = 100.0 * math.cos(h) / 111_132.0
        dlon = 100.0 * math.sin(h) / (111_320.0 * math.cos(math.radians(lat)))
        x1, y1 = self.dcs_to_arma(lat + dlat, lon + dlon)
        return (math.degrees(math.atan2(x1 - x0, y1 - y0)) + 360.0) % 360.0

    def to_json(self) -> dict:
        return {
            "version": 1,
            "utm_zone": self.utm_zone,
            "hemisphere": "N" if self.north else "S",
            "origin_e": self.origin_e,
            "origin_n": self.origin_n,
            "model": self.model,
            "affine": [list(self.affine[0]), list(self.affine[1])],
            "fit": self.fit,
            "notes": self.notes,
        }

    def save(self, path: str) -> None:
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(self.to_json(), fh, indent=2)
            fh.write("\n")

    @classmethod
    def from_json(cls, d: dict) -> "Transform":
        if d.get("version") != 1:
            raise ValueError(f"unsupported transform.json version {d.get('version')}")
        aff = d.get("affine", [list(IDENTITY[0]), list(IDENTITY[1])])
        return cls(
            utm_zone=int(d["utm_zone"]),
            origin_e=float(d["origin_e"]),
            origin_n=float(d["origin_n"]),
            north=d.get("hemisphere", "N").upper() == "N",
            model=d.get("model", "identity"),
            affine=(tuple(map(float, aff[0])), tuple(map(float, aff[1]))),  # type: ignore[arg-type]
            fit=d.get("fit", {}),
            notes=d.get("notes", ""),
        )

    @classmethod
    def load(cls, path: str) -> "Transform":
        with open(path, encoding="utf-8") as fh:
            return cls.from_json(json.load(fh))


def box_origin(center_lat: float, center_lon: float, size_m: float, snap_m: float = 100.0,
               zone: Optional[int] = None) -> Tuple[int, float, float]:
    """SW corner (UTM) of a square box centred on a point, snapped to a round number."""
    z = zone or utm_zone_for(center_lon)
    e, n = ll_to_utm(center_lat, center_lon, z)
    oe = math.floor((e - size_m / 2) / snap_m) * snap_m
    on = math.floor((n - size_m / 2) / snap_m) * snap_m
    return z, oe, on
