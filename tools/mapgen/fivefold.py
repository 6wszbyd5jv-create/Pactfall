"""Generates the Fivefold blitz map: an original 5-power board drawn as two triangles of
rivals that share a hinge power.

The map is defined by one seed point per province (plus impassable mountain seeds). A
warped Voronoi diagram of the seeds gives every province's shape, and shared borders give
the adjacency, so the graph and the drawing can never disagree. Coasts get an extra fractal
field, and open ocean rings the continent (only the OUTER seas may claim it).

Geology behind the shapes: an old core craton in the east (Meridia, Zahrani) with a straight
faulted coast and a pull-apart basin (the Ember Sea); western terranes docked against it
later, and the massif marks that suture; the Norhaven isles rifted off the west (The Sound
is the drowned rift); the south coast is drowned river valleys, so it is deeply indented.

    python tools/mapgen/fivefold.py            # writes src/shared/Maps/Fivefold*.luau
    python tools/mapgen/fivefold.py --preview out/fivefold.png

Needs shapely>=2.1 (and matplotlib for --preview).
"""

import argparse
import math
import os
import random
import sys

import shapely
from shapely.geometry import LineString, MultiPoint, Point, Polygon, box
from shapely.ops import polygonize, polylabel, unary_union

W, H = 360.0, 272.0  # board size in generator units
# The board is drawn SCALE times bigger than the generator's units, so names, forts and tokens
# (fixed sizes in studs on the board) get more room without changing a single border.
SCALE = 1.15

# Powers ------------------------------------------------------------------------------
# id, name, colour. Each power has its own shape on the board:
POWERS = [
    ("NOR", "Norhaven", (70, 120, 200)),   # island kingdom in the north-west; fleets carry its armies
    ("AUR", "Aurelia", (80, 160, 80)),     # peninsula in the south-west, joined to the continent by one neck
    ("MER", "Meridia", (215, 175, 50)),    # long empire down the east, the hinge: 4 homes on two seas, 4 units
    ("ZAH", "Zahrani", (205, 95, 55)),     # safe corner in the south-east, behind the Ember Sea
    ("VOL", "Volskaya", (150, 85, 170)),   # landlocked kingdom in the heart of the continent: armies only
]

# Provinces ---------------------------------------------------------------------------
# One seed per province. A Voronoi diagram of all seeds gives the shapes; land next to sea
# becomes coast. id, name, x, y, kind ("land" or "sea"), stronghold, home
L, S = "land", "sea"
SEEDS = [
    # Seas
    ("WLD", "Wild Sea", 24, 58, S, False, None),
    ("WON", "The Deep", 13, 129, S, False, None),
    ("GRS", "Grey Sea", 94, 49, S, False, None),
    ("CHN", "The Sound", 128, 98, S, False, None),
    ("MST", "Mist Strait", 85, 142, S, False, None),
    ("WOC", "Far Ocean", 60, 188, S, False, None),
    ("OSG", "Ostra Bay", 149, 160, S, False, None),
    ("SUS", "Sunset Sea", 92, 256, S, False, None),
    ("NRW", "Cold Sea", 182, 23, S, False, None),
    ("FRS", "Frost Sea", 317, 13, S, False, None),
    ("MDW", "Middle Sea", 196, 226, S, False, None),
    ("MDE", "Ilvar Bay", 281, 233, S, False, None),
    ("EMB", "Ember Sea", 282, 203, S, False, None),
    # Norhaven: the island
    ("NHV", "Norhaven", 44, 50, L, True, "NOR"),
    ("SKA", "Skarnes", 83, 69, L, True, "NOR"),
    ("HOL", "Holmvik", 47, 87, L, True, "NOR"),
    ("KRK", "Kirkby", 53, 146, L, True, None),
    # The west
    ("WMR", "Westmarch", 150, 82, L, False, None),
    ("OST", "Ostra", 147, 102, L, True, None),
    ("MOR", "Moorland", 180, 80, L, False, None),
    ("MRW", "Mardale", 183, 122, L, False, None),
    ("ESK", "Eskdale", 153, 124, L, True, None),
    ("THW", "Thornwick", 162, 145, L, True, None),
    # Aurelia: the peninsula
    ("SER", "Serra", 108, 203, L, False, None),
    ("BRE", "Brenmoor", 173, 174, L, False, None),
    ("CAS", "Castelle", 152, 213, L, True, "AUR"),
    ("VIN", "Vinara", 152, 192, L, True, "AUR"),
    ("AUR", "Aurel", 144, 211, L, True, "AUR"),
    ("SOL", "Solenne", 131, 245, L, True, None),
    # Volskaya: landlocked
    ("LSK", "Lesk", 252, 153, L, False, None),
    ("SKR", "Skerra", 201, 71, L, False, None),
    ("KOR", "Korvet", 225, 39, L, False, None),
    ("KRA", "Kravets", 188, 75, L, True, "VOL"),
    ("VOL", "Volsk", 206, 106, L, True, "VOL"),
    ("ZEM", "Zemlya", 208, 119, L, True, "VOL"),
    ("DUN", "Dunholm", 196, 156, L, False, None),
    # The north cape
    ("TRN", "Tarnholm", 249, 39, L, False, None),
    ("KSR", "Kesra", 245, 83, L, True, None),
    # Meridia: the long eastern empire, the hinge
    ("NPT", "Northport", 277, 47, L, True, "MER"),
    ("BEL", "Belozem", 318, 110, L, False, None),
    ("MER", "Meridia", 313, 95, L, True, "MER"),
    ("EGT", "Eastgate", 270, 115, L, True, "MER"),
    ("YAR", "Yarvik", 326, 133, L, False, None),
    ("SPT", "Southport", 262, 139, L, True, "MER"),
    # The south
    ("EMK", "Eastmark", 229, 121, L, True, None),
    ("VRN", "Varnholt", 224, 160, L, False, None),
    ("TAV", "Tavrin", 208, 190, L, False, None),
    ("LWL", "Lowmere", 191, 197, L, False, None),
    ("GLN", "Glenmouth", 203, 235, L, True, None),
    ("ILV", "Ilvar", 237, 185, L, True, None),
    # Zahrani: the safe corner
    ("RIM", "Rimal", 304, 207, L, False, None),
    ("TAM", "Tamar", 309, 153, L, False, None),
    ("HAR", "Harim", 311, 177, L, True, None),
    ("QAS", "Qasr", 295, 226, L, True, "ZAH"),
    ("SAF", "Safir", 326, 229, L, True, "ZAH"),
    ("ZAH", "Zahra", 292, 246, L, True, "ZAH"),
]

# Seas that may spread into the ocean ring around the continent (the rest are inland or enclosed)
OUTER = {"WLD", "WON", "GRS", "NRW", "FRS", "EOC", "MDE", "MDW", "SUS", "WOC"}

MOUNTAINS = [(169, 127)]  # one massif where the west, Aurelia and Volskaya meet

# Starting units: province -> "army" | "fleet"
START = {
    "NOR": {"NHV": "fleet", "SKA": "fleet", "HOL": "fleet"},
    "AUR": {"CAS": "fleet", "VIN": "army", "AUR": "fleet"},
    "MER": {"NPT": "fleet", "SPT": "fleet", "MER": "army", "EGT": "army"},
    "ZAH": {"ZAH": "fleet", "QAS": "fleet", "SAF": "army"},
    "VOL": {"KRA": "army", "VOL": "army", "ZEM": "army"},
}

CUTS = []

MIN_BORDER = 3.0  # shared borders shorter than this don't make provinces adjacent
CLEAR_BORDER = 7.0  # every border should be at least this long, so no corner reads as a touch


# Organic cells ----------------------------------------------------------------------
# Plain Voronoi cells look like crystals. Instead every point of the board is given to the
# nearest seed after the point is pushed around by a smooth noise field (a warped Voronoi),
# with an optional size weight per seed, on a fine raster. The raster's staircase borders
# are then merged into one line network, simplified and smoothed with the junctions held
# fixed, and rebuilt into faces, so neighbours always share exactly the same line.

RES = 0.5          # raster step in studs
WARP = [(70, 7.0), (34, 3.5), (16, 1.4), (7, 0.7)]  # (wavelength, amplitude) of the noise octaves
# Coasts are rougher than inland borders: an extra fractal field shifts every land/sea boundary.
COAST = [(40, 5.0), (20, 3.0), (10, 1.6), (5, 0.8), (2.5, 0.4)]
# Open ocean rings the continent: within MARGIN studs of the board's edge (give or take the
# OUTLINE noise) only the OUTER seas may claim the water, so they link up around the coast.
MARGIN = 16.0
PAD_N, PAD_E = 20.0, 16.0  # the north and east coasts sit further in, so the land does not fill the board
OUTLINE = [(140, 10.0), (60, 5.0)]
LOST = []          # seeds whose own spot was taken by a neighbour (a layout error)
SEA_IDX = set()    # filled by build_graph: indices of sea seeds
OUTER_IDX = set()  # ... and of seas allowed into the ocean ring
WARP_SEED = 11
SIZES = {"SKR": -1.79, "#0": -0.46, "VOL": -0.31, "KRA": 0.07, "ZEM": -0.82}  # province id (or "#0" for a massif) -> weight (bigger = larger cell)


def _fbm(xs, ys, octaves, seed):
    import numpy as np
    rng = random.Random(seed)
    out = np.zeros_like(xs)
    for wave, amp in octaves:
        for _ in range(3):
            ang = rng.random() * math.tau
            k = math.tau / wave
            out += amp / 2 * np.sin(math.cos(ang) * k * xs + math.sin(ang) * k * ys + rng.random() * math.tau)
    return out


def _warp_field(xs, ys):
    import numpy as np
    rng = random.Random(WARP_SEED)
    wx = np.zeros_like(xs)
    wy = np.zeros_like(xs)
    for wave, amp in WARP:
        for _ in range(3):
            ang = rng.random() * math.tau
            k = math.tau / wave
            kx, ky = math.cos(ang) * k, math.sin(ang) * k
            wx += amp / 2 * np.sin(kx * xs + ky * ys + rng.random() * math.tau)
            ang = rng.random() * math.tau
            kx, ky = math.cos(ang) * k, math.sin(ang) * k
            wy += amp / 2 * np.sin(kx * xs + ky * ys + rng.random() * math.tau)
    return wx, wy


def _chaikin(coords, n=2):
    for _ in range(n):
        if len(coords) < 3:
            return coords
        out = [coords[0]]
        for p, q in zip(coords[:-1], coords[1:]):
            out.append((0.75 * p[0] + 0.25 * q[0], 0.75 * p[1] + 0.25 * q[1]))
            out.append((0.25 * p[0] + 0.75 * q[0], 0.25 * p[1] + 0.75 * q[1]))
        out.append(coords[-1])
        coords = out
    return coords


def voronoi(seeds, weights=None):
    import numpy as np
    nx, ny = int(W / RES), int(H / RES)
    xs, ys = np.meshgrid((np.arange(nx) + 0.5) * RES, (np.arange(ny) + 0.5) * RES)
    wx, wy = _warp_field(xs, ys)
    px, py = xs + wx, ys + wy
    best = np.full(xs.shape, np.inf)
    label = np.zeros(xs.shape, dtype=np.int32)
    swx, swy = _warp_field(np.array([q[0] for q in seeds], float), np.array([q[1] for q in seeds], float))
    coast = _fbm(xs, ys, COAST, WARP_SEED + 1)
    edge = np.minimum(np.minimum(xs, W - xs - PAD_E), np.minimum(ys - PAD_N * np.clip((xs - 110) / 60, 0, 1), H - ys)) + _fbm(xs, ys, OUTLINE, WARP_SEED + 2) + 1.5 * coast
    ring = edge < MARGIN
    for i, (sx, sy) in enumerate(seeds):
        w = (weights or {}).get(i, 0.0)
        tx, ty = sx + swx[i], sy + swy[i]  # compare in warped space, so a seed always lies in its own cell
        d = np.sqrt((px - tx) ** 2 + (py - ty) ** 2) - w
        if i in SEA_IDX:
            d = d + coast
        if OUTER_IDX and i not in OUTER_IDX:
            d = np.where(ring, np.inf, d)
        m = d < best
        best[m] = d[m]
        label[m] = i
    LOST.clear()
    for i, (sx, sy) in enumerate(seeds):
        if label[min(ny - 1, int(sy / RES)), min(nx - 1, int(sx / RES))] != i:
            LOST.append(i)  # the seed's own spot went to another province (usually the sea)
    # keep each label's component that holds its seed; give stray islands to a neighbour
    boxes = [[] for _ in seeds]
    for r in range(ny):
        row = label[r]
        c0 = 0
        for c in range(1, nx + 1):
            if c == nx or row[c] != row[c0]:
                boxes[row[c0]].append(box(c0 * RES, r * RES, c * RES, (r + 1) * RES))
                c0 = c
    raw = []
    for i, bs in enumerate(boxes):
        assert bs, "seed %d has no cell" % i
        g = unary_union(bs)
        if g.geom_type == "MultiPolygon":
            sx, sy = seeds[i]
            g = max(g.geoms, key=lambda q: (q.distance(Point(sx, sy)) == 0, q.area))
        raw.append(Polygon(g.exterior))
    # one shared line network: simplify and smooth each line between junctions
    net = shapely.line_merge(unary_union([c.boundary for c in raw] + [box(0, 0, W, H).boundary]))
    lines = []
    sea_label = np.isin(label, list(SEA_IDX)) if SEA_IDX else np.zeros(label.shape, bool)

    def is_coast(ln):
        # look a little to each side of the line's middle: sea on one side, land on the other
        n = len(ln.coords)
        (x0, y0), (x1, y1) = ln.coords[n // 2 - 1 if n > 1 else 0], ln.coords[n // 2]
        dx, dy = x1 - x0, y1 - y0
        L = math.hypot(dx, dy) or 1
        mx, my = (x0 + x1) / 2, (y0 + y1) / 2
        sides = []
        for sgn in (1, -1):
            qx, qy = mx - dy / L * RES * 1.5 * sgn, my + dx / L * RES * 1.5 * sgn
            c, r = min(nx - 1, max(0, int(qx / RES))), min(ny - 1, max(0, int(qy / RES)))
            sides.append(bool(sea_label[r, c]))
        return sides[0] != sides[1]

    for ln in getattr(net, "geoms", [net]):
        coords = list(ln.coords)
        on_frame = all(min(abs(x), abs(x - W)) < 1e-6 or min(abs(y), abs(y - H)) < 1e-6 for x, y in coords)
        if on_frame:
            lines.append(LineString(list(ln.simplify(RES).coords)))
        elif is_coast(ln):
            lines.append(LineString(_chaikin(list(ln.simplify(RES * 0.7).coords), 1)))
        else:
            lines.append(LineString(_chaikin(list(ln.simplify(RES * 1.4).coords), 2)))
    faces = list(polygonize(unary_union(lines)))
    out = []
    used = set()
    for i, c in enumerate(raw):
        sx, sy = seeds[i]
        f = [k for k, q in enumerate(faces) if q.contains(Point(sx, sy))]
        k = f[0] if f else max(range(len(faces)), key=lambda k: faces[k].intersection(c).area)
        used.add(k)
        out.append(faces[k])
    # stray slivers left by the smoothing join the neighbour they share the most border with
    for k, q in enumerate(faces):
        if k in used:
            continue
        rp = q.representative_point()
        own = int(label[min(ny - 1, int(rp.y / RES)), min(nx - 1, int(rp.x / RES))])
        sea = own in SEA_IDX
        cands = [j for j in range(len(out)) if out[j].distance(q) < 1e-6]
        same = [j for j in cands if (j in SEA_IDX) == sea] or cands or list(range(len(out)))
        j = own if own in cands else max(same, key=lambda j: out[j].boundary.intersection(q.boundary).length)
        g = unary_union([out[j], q])
        out[j] = g if g.geom_type == "Polygon" else max(g.geoms, key=lambda x: x.area)
    return out


def shared_border(a, b):
    g = a.boundary.intersection(b.boundary)
    if g.is_empty:
        return None, 0.0
    merged = shapely.line_merge(unary_union([x for x in getattr(g, "geoms", [g]) if x.length > 0])) if g.length > 0 else None
    return merged, g.length


def build_graph():
    ids = [s[0] for s in SEEDS]
    assert len(set(ids)) == len(ids), "duplicate ids"
    pts = [(s[2], s[3]) for s in SEEDS] + list(MOUNTAINS)
    SEA_IDX.clear()
    OUTER_IDX.clear()
    for i, s in enumerate(SEEDS):
        if s[4] == "sea":
            SEA_IDX.add(i)
            if s[0] in OUTER:
                OUTER_IDX.add(i)
    weights = {i: SIZES[s[0]] for i, s in enumerate(SEEDS) if s[0] in SIZES}
    for k in range(len(MOUNTAINS)):  # massifs can be weighted too, as "#0", "#1", ...
        if "#%d" % k in SIZES:
            weights[len(SEEDS) + k] = SIZES["#%d" % k]
    cells = voronoi(pts, weights)
    prov = {s[0]: {"id": s[0], "name": s[1], "x": s[2], "y": s[3], "base": s[4], "sc": s[5], "home": s[6], "cell": cells[i]}
            for i, s in enumerate(SEEDS)}
    touch = {}
    for i in range(len(ids)):
        for j in range(i + 1, len(ids)):
            a, b = prov[ids[i]], prov[ids[j]]
            if not a["cell"].intersects(b["cell"]):
                continue
            line, length = shared_border(a["cell"], b["cell"])
            if length >= MIN_BORDER and (ids[i], ids[j]) not in CUTS and (ids[j], ids[i]) not in CUTS:
                touch[(ids[i], ids[j])] = line
    # land next to sea is coast
    for (a, b) in touch:
        pa, pb = prov[a], prov[b]
        if pa["base"] == "land" and pb["base"] == "sea":
            pa["coast"] = True
        if pb["base"] == "land" and pa["base"] == "sea":
            pb["coast"] = True
    for p in prov.values():
        p["kind"] = "sea" if p["base"] == "sea" else ("coast" if p.get("coast") else "land")
    edges = []
    for (a, b), line in touch.items():
        ka, kb = prov[a]["kind"], prov[b]["kind"]
        if ka == "sea" and kb == "sea":
            edges.append((a, b, "fleet"))
        elif ka == "sea" or kb == "sea":
            edges.append((a, b, "fleet"))
        elif ka == "coast" and kb == "coast":
            # coasts share a shoreline if their border reaches a sea both of them touch
            seas = [s for s in prov if prov[s]["kind"] == "sea"
                    and ((a, s) in touch or (s, a) in touch) and ((b, s) in touch or (s, b) in touch)]
            shore = False
            ends = [Point(c) for c in (line.coords if line.geom_type == "LineString" else [])]
            if line.geom_type == "MultiLineString":
                for g in line.geoms:
                    ends += [Point(g.coords[0]), Point(g.coords[-1])]
            elif ends:
                ends = [ends[0], ends[-1]]
            for s in seas:
                if any(prov[s]["cell"].distance(e) < 1e-6 for e in ends):
                    shore = True
            edges.append((a, b, "both" if shore else "army"))
        else:
            edges.append((a, b, "army"))
    return prov, edges, cells[len(SEEDS):]


# Rough borders ----------------------------------------------------------------------

def displace(p0, p1, rng, depth, rough):
    if depth == 0:
        return [p0]
    mx, my = (p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    length = math.hypot(dx, dy)
    off = (rng.random() * 2 - 1) * min(rough * length, 3.0)
    nx, ny = -dy / (length or 1), dx / (length or 1)
    m = (mx + nx * off, my + ny * off)
    return displace(p0, m, rng, depth - 1, rough) + displace(m, p1, rng, depth - 1, rough)


def rough_line(coords, key, rough):
    rng = random.Random(key)
    out = []
    for i in range(len(coords) - 1):
        p0, p1 = coords[i], coords[i + 1]
        seg = math.dist(p0, p1)
        depth = 4 if seg > 30 else (3 if seg > 12 else (2 if seg > 5 else 0))
        out += displace(p0, p1, rng, depth, rough)
    out.append(coords[-1])
    return out


def rough_cells(prov, holes):
    """Rebuild every cell from roughened edges, so neighbours share the same jagged line."""
    cells = [(pid, p["cell"], p["kind"]) for pid, p in prov.items()] + [("#%d" % i, c, "mtn") for i, c in enumerate(holes)]
    lines = []
    seen = set()
    for i in range(len(cells)):
        for j in range(i + 1, len(cells)):
            a, b = cells[i], cells[j]
            g = a[1].boundary.intersection(b[1].boundary)
            if g.is_empty or g.length == 0:
                continue
            kinds = {a[2], b[2]}
            rough = 0.08 if kinds == {"sea"} else (0.34 if "sea" in kinds or "mtn" in kinds else 0.16)
            merged = shapely.line_merge(unary_union([x for x in getattr(g, "geoms", [g]) if x.length > 0]))
            for seg in getattr(merged, "geoms", [merged]):
                coords = list(seg.coords)
                key = "|".join(sorted([a[0], b[0]])) + str(coords[0])
                lines.append(LineString(rough_line(coords, key, rough) if rough > 0 else coords))
                seen.add(key)
    lines.append(box(0, 0, W, H).boundary)
    faces = list(polygonize(unary_union(lines)))
    out = {}
    for pid, cell, kind in cells:
        if pid.startswith("#"):
            x, y = MOUNTAINS[int(pid[1:])]
            for f in faces:
                if f.contains(Point(x, y)):
                    out[pid] = f
            continue
        p = prov[pid]
        seed = Point(p["x"], p["y"])
        best = None
        for f in faces:
            if f.contains(seed):
                best = f
                break
        if best is None:  # fall back to the face overlapping the original cell most
            best = max(faces, key=lambda f: f.intersection(cell).area)
        out[pid] = best
    return out


# Junction peaks ---------------------------------------------------------------------
# Where two provinces that are NOT neighbours still touch at a corner (four provinces meeting
# at a point, or a sliver of border under MIN_BORDER), the board can't show whether they
# connect. Like the mountain knots on old maps, we drop a small peak (or a rocky islet at
# sea) on that corner, so the eye sees clearly that the two don't touch.

def junction_features(prov, edges):
    adj = {(a, b) for a, b, _ in edges} | {(b, a) for a, b, _ in edges}
    ids = list(prov)
    feats = []
    for i in range(len(ids)):
        for j in range(i + 1, len(ids)):
            a, b = ids[i], ids[j]
            if (a, b) in adj:
                continue
            ca, cb = prov[a]["cell"], prov[b]["cell"]
            if not ca.intersects(cb):
                continue
            g = ca.boundary.intersection(cb.boundary)
            if g.is_empty:
                continue
            c = g.centroid
            r = 2.6 + g.length / 2
            sea = prov[a]["kind"] == "sea" or prov[b]["kind"] == "sea"
            # merge with a feature already on this corner
            for f in feats:
                if math.dist((f[1], f[2]), (c.x, c.y)) < f[3] + r:
                    break
            else:
                feats.append(["islet" if sea else "peak", c.x, c.y, r])
    # a peak touching any sea becomes an islet only if all around it is sea; mixed corners stay peaks
    for f in feats:
        around = [pid for pid, p in prov.items() if p["cell"].distance(Point(f[1], f[2])) < 1e-6]
        f[0] = "islet" if all(prov[pid]["kind"] == "sea" for pid in around) else "peak"
    return feats


def mountain_features(holes):
    """One mountain symbol on each massif (a MOUNTAINS cell), at its widest point. The board
    paints the massif itself solid grey. Kind "ridge": drawn without a scree disc."""
    feats = []
    for h in holes:
        c = polylabel(h, tolerance=0.3)
        r = max(2.5, min(6.0, h.exterior.distance(c) * 0.75))
        feats.append(["ridge", c.x, c.y, r])
    return feats


# BoardView's fixed sizes, in studs on the board, converted to generator units
LABEL_DY = 5.8 / SCALE                          # the name sits this far below the pos
FORT_DX, FORT_DY = -7.4 / SCALE, -5.2 / SCALE    # ... and the fort disc up and to the left


def _name_box(name, x, y):
    """The board's name label centred at (x, y): 2.2 studs tall, about 1.35 studs a letter,
    at most 14 wide (BoardView scales longer names down)."""
    w = min(14.0, 1.35 * len(name)) / SCALE
    return box(x - w / 2, y - 1.1 / SCALE, x + w / 2, y + 1.1 / SCALE)


def _best_spot(inner, shape_at, want, avoid, step=0.6):
    """The point nearest `want` where shape_at(point) lies inside `inner` and clear of `avoid`."""
    x0, y0, x1, y1 = inner.bounds
    best, bc = want, None
    y = y0
    while y <= y1:
        x = x0
        while x <= x1:
            g = shape_at(x, y)
            c = 20 * g.difference(inner).area + 20 * (g.intersection(avoid).area if avoid is not None else 0)
            c += 0.05 * math.hypot(x - want[0], y - want[1])
            if bc is None or c < bc:
                best, bc = (x, y), c
            x += step
        y += step
    return best


def place_marks(p, shape, pos):
    """Where the board puts a land province's name and fort: the default spots around its pos
    when they fit inside it, otherwise the nearest spots that do, clear of the unit token."""
    if p["kind"] == "sea":
        return None, None
    inner = shape.buffer(-0.6)
    if inner.is_empty:
        return None, None
    if inner.geom_type != "Polygon":
        inner = max(inner.geoms, key=lambda g: g.area)
    x, y = pos
    token = Point(x, y).buffer(3.2 / SCALE)
    want = (x, y + LABEL_DY)
    if _name_box(p["name"], *want).difference(inner).area < 0.05:
        label = want
    else:
        label = _best_spot(inner, lambda a, b: _name_box(p["name"], a, b), want, token)
    fort = None
    if p["sc"]:
        taken = unary_union([token, _name_box(p["name"], *label).buffer(0.4)])
        want = (x + FORT_DX, y + FORT_DY)
        disc = lambda a, b: Point(a, b).buffer(3.6 / SCALE, quad_segs=4)
        if disc(*want).difference(inner).area < 0.05 and not disc(*want).intersects(taken):
            fort = want
        else:
            fort = _best_spot(inner, disc, want, taken)
    return label, fort


def carve(shapes, feats):
    for _, x, y, r in feats:
        hole = Point(x, y).buffer(r, quad_segs=6)
        for pid, poly in list(shapes.items()):
            if poly.intersects(hole):
                cut = poly.difference(hole)
                if cut.geom_type != "Polygon":
                    cut = max(cut.geoms, key=lambda g: g.area)
                shapes[pid] = cut


def ring_coords(poly):
    return [(round(x, 1), round(y, 1)) for x, y in poly.exterior.coords]


def triangles(poly):
    tris = shapely.constrained_delaunay_triangles(poly)
    out = []
    for t in tris.geoms:
        if t.area < 1e-6:
            continue
        c = list(t.exterior.coords)[:3]
        for x, y in c:
            out.append((round(x, 1), round(y, 1)))
    return out


def to_studs(x, y):
    return round((x - W / 2) * SCALE, 1), round((y - H / 2) * SCALE, 1)


def lua_def(prov, edges):
    lines = [
        "--!strict",
        "-- GENERATED by tools/mapgen/fivefold.py -- edit the generator, not this file.",
        "-- The Fivefold: an original 5-power blitz map. Two triangles of rivals (Norhaven,",
        "-- Aurelia and Meridia in the west; Meridia, Zahrani and Volskaya in the east) share",
        "-- Meridia, the hinge, which starts with 4 homes and 4 units.",
        "return {",
        '\tname = "The Fivefold",',
    ]
    n_sc = sum(1 for p in prov.values() if p["sc"])
    lines.append("\tvictory = %d, -- of %d strongholds (blitz ends on rounds, so this only matters in classic mode)" % (n_sc // 2 + 1, n_sc))
    lines.append("\tfactions = {")
    for fid, name, (r, g, b) in POWERS:
        start = ", ".join('{ at = "%s", kind = "%s" }' % (at, k) for at, k in START[fid].items())
        lines.append('\t\t{ id = "%s", name = "%s", color = { r = %d, g = %d, b = %d }, start = { %s } },' % (fid, name, r, g, b, start))
    lines.append("\t},")
    lines.append("\tprovinces = {")
    for s in SEEDS:
        p = prov[s[0]]
        x, y = to_studs(*p["label"])
        home = '"%s"' % p["home"] if p["home"] else "nil"
        extra = ""
        for key, field in (("name_at", "labelAt"), ("fort_at", "fortAt")):
            at = p.get(key)
            # only where it differs from the board's default spot
            dflt = (p["label"][0], p["label"][1] + LABEL_DY) if key == "name_at" else (p["label"][0] + FORT_DX, p["label"][1] + FORT_DY)
            if at and math.hypot(at[0] - dflt[0], at[1] - dflt[1]) > 0.3:
                ax, ay = to_studs(*at)
                extra += ", %s = { x = %s, y = %s }" % (field, ax, ay)
        lines.append('\t\t{ id = "%s", name = "%s", kind = "%s", stronghold = %s, home = %s, pos = { x = %s, y = %s }%s },'
                     % (p["id"], p["name"], p["kind"], "true" if p["sc"] else "false", home, x, y, extra))
    lines.append("\t},")
    lines.append("\tedges = {")
    for a, b, k in sorted(edges):
        lines.append('\t\t{ "%s", "%s", "%s" },' % (a, b, k))
    lines.append("\t},")
    lines.append("}")
    return "\n".join(lines) + "\n"


def fmt(v):
    return ("%.1f" % v).rstrip("0").rstrip(".")


KINDS = {}


def coasts(shapes):
    land = unary_union([g for pid, g in shapes.items() if KINDS.get(pid) != "sea"])
    out = []
    for pid, g in shapes.items():
        if KINDS.get(pid) != "sea":
            continue
        shore = g.boundary.intersection(land.boundary)
        shore = shapely.line_merge(unary_union([x for x in getattr(shore, "geoms", [shore]) if x.length > 0])) if shore.length > 0 else None
        if shore is None:
            continue
        for seg in getattr(shore, "geoms", [shore]):
            if seg.length > 2:
                out.append([(round(x, 1), round(y, 1)) for x, y in seg.coords])
    return out


def lua_geometry(shapes, feats):
    lines = [
        "-- GENERATED by tools/mapgen/fivefold.py -- triangles and outlines in studs (x, z).",
        "-- tris: flat list x1,z1,x2,z2,x3,z3,...  rings: list of flat x,z lists",
        "return {",
    ]
    for pid in [s[0] for s in SEEDS]:
        poly = shapes[pid]
        tri = []
        for x, y in triangles(poly):
            sx, sy = to_studs(x, y)
            tri += [fmt(sx), fmt(sy)]
        ring = []
        for x, y in ring_coords(poly):
            sx, sy = to_studs(x, y)
            ring += [fmt(sx), fmt(sy)]
        lines.append("\t%s = { tris = {%s}, rings = {{%s}} }," % (pid, ",".join(tri), ",".join(ring)))
    # coastlines (land against sea), drawn as surf on the board
    lines.append("\t_coasts = {")
    for line in coasts(shapes):
        flat = []
        for x, y in line:
            sx, sy = to_studs(x, y)
            flat += [fmt(sx), fmt(sy)]
        lines.append("\t\t{%s}," % ",".join(flat))
    lines.append("\t},")
    # corner peaks and islets: { kind, x, z, radius } (see junction_features)
    # massifs: impassable ground between provinces, drawn as rock under the peaks
    lines.append("\t_mountains = {")
    for hid in sorted(k for k in shapes if k.startswith("#")):
        poly = shapes[hid]
        tri, ring = [], []
        for x, y in triangles(poly):
            sx, sy = to_studs(x, y)
            tri += [fmt(sx), fmt(sy)]
        for x, y in ring_coords(poly):
            sx, sy = to_studs(x, y)
            ring += [fmt(sx), fmt(sy)]
        lines.append("\t\t{ tris = {%s}, rings = {{%s}} }," % (",".join(tri), ",".join(ring)))
    lines.append("\t},")
    lines.append("\t_features = {")
    for kind, x, y, r in feats:
        sx, sy = to_studs(x, y)
        lines.append('\t\t{ kind = "%s", x = %s, z = %s, r = %s },' % (kind, fmt(sx), fmt(sy), fmt(r * SCALE)))
    lines.append("\t},")
    lines.append("}")
    return "\n".join(lines) + "\n"


def preview(prov, shapes, edges, path, holes, feats=()):
    import matplotlib
    import matplotlib.patches
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    colours = {fid: tuple(c / 255 for c in rgb) for fid, _, rgb in POWERS}
    fig, ax = plt.subplots(figsize=(13, 10))
    for hid, h in shapes.items():
        if not hid.startswith("#"):
            continue
        xs, ys = h.exterior.xy
        ax.fill(xs, ys, color=(0.52, 0.52, 0.53), ec=(0.3, 0.3, 0.3), lw=0.8)
    for pid, poly in shapes.items():
        if pid.startswith("#"):
            continue
        p = prov[pid]
        if p["kind"] == "sea":
            c = (0.55, 0.72, 0.88)
        elif p["home"]:
            c = tuple(0.55 + 0.45 * v for v in colours[p["home"]])
        else:
            c = (0.86, 0.82, 0.70)
        xs, ys = poly.exterior.xy
        ax.fill(xs, ys, color=c, ec=(0.3, 0.3, 0.3), lw=0.8)
    for a, b, k in edges:
        if k == "both" or (prov[a]["kind"] == "sea" and prov[b]["kind"] == "sea"):
            continue
    for kind, x, y, r in feats:
        if kind != "ridge":
            ax.add_patch(matplotlib.patches.Circle((x, y), r, color=(0.5, 0.46, 0.42) if kind == "peak" else (0.62, 0.58, 0.5), zorder=4))
        ax.plot(x, y, marker="^", ms=r * 2.4, color=(0.36, 0.33, 0.3), mec=(0.95, 0.95, 0.95), zorder=4)
    names = {sd[0]: sd[1] for sd in SEEDS}
    for pid, p in prov.items():
        x, y = p["label"]
        sea = p["kind"] == "sea"
        # the same spots the board uses: name below the pos, fort up-left, unless moved to fit
        tx, ty = p.get("name_at") or (x, y + (4 if sea else LABEL_DY))
        ax.text(tx, ty, names[pid].upper() if sea else names[pid], ha="center", va="center",
                fontsize=8 if sea else 9, style="italic" if sea else "normal",
                color=(0.15, 0.3, 0.5) if sea else (0.18, 0.13, 0.09), weight="normal" if sea else "bold")
        if p["sc"]:
            # Supply centres: a bronze frame; the owner's flag fills it, neutrals stay cream
            fx, fy = p.get("fort_at") or (x + FORT_DX, y + FORT_DY)
            rr = 3.6 / SCALE
            ax.add_patch(matplotlib.patches.Circle((fx, fy), rr, color=(0.47, 0.36, 0.2), zorder=5))
            ax.add_patch(matplotlib.patches.Circle((fx, fy), rr - 0.5, color=(0.98, 0.96, 0.89), zorder=5))
            if p["home"]:
                fw, fh = 1.62 * (rr - 0.45), 1.12 * (rr - 0.45)
                ax.add_patch(matplotlib.patches.Rectangle((fx - fw / 2, fy - fh / 2), fw, fh, color=colours[p["home"]], zorder=6))
                ax.add_patch(matplotlib.patches.Rectangle((fx - fw / 2, fy - fh / 6), fw, fh / 3, color=(0.96, 0.95, 0.91), zorder=6))
            else:
                ax.plot(fx, fy, marker="s", ms=4, color=(0.21, 0.16, 0.13), zorder=6)
        unit = None
        for fid, units in START.items():
            if pid in units:
                unit = (fid, units[pid])
        if unit:
            ax.plot(x, y, marker="o" if unit[1] == "army" else "^", ms=10, color=colours[unit[0]], mec="k", zorder=6)
    ax.set_xlim(0, W)
    ax.set_ylim(H, 0)
    ax.set_aspect("equal")
    ax.axis("off")
    fig.tight_layout()
    fig.savefig(path, dpi=110)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview")
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "..", "src", "shared", "Maps"))
    ap.add_argument("--no-write", action="store_true")
    args = ap.parse_args()
    prov, edges, holes = build_graph()
    # the warped cells are already organic; only coasts get a little extra surf-line detail
    shapes = {pid: p["cell"] for pid, p in prov.items()}
    for i, h in enumerate(holes):
        shapes["#%d" % i] = h
    for pid, p in prov.items():
        KINDS[pid] = p["kind"]
    feats = junction_features(prov, edges)
    carve(shapes, feats)
    feats = feats + mountain_features(holes)
    for pid, p in prov.items():
        lab = shapes[pid].buffer(-1.5) if shapes[pid].area > 40 else shapes[pid]
        if lab.is_empty:
            lab = shapes[pid]
        c = polylabel(lab if lab.geom_type == "Polygon" else max(lab.geoms, key=lambda g: g.area), tolerance=0.5)
        p["label"] = (c.x, c.y)
        p["name_at"], p["fort_at"] = place_marks(p, shapes[pid], p["label"])
    if not args.no_write:
        with open(os.path.join(args.out, "Fivefold.luau"), "w") as f:
            f.write(lua_def(prov, edges))
        with open(os.path.join(args.out, "FivefoldGeometry.luau"), "w") as f:
            f.write(lua_geometry(shapes, feats))
    if args.preview:
        os.makedirs(os.path.dirname(os.path.abspath(args.preview)), exist_ok=True)
        preview(prov, shapes, edges, args.preview, holes, feats)
    print("%d provinces, %d edges, %d mountain peaks" % (len(prov), len(edges), len(feats)))


if __name__ == "__main__":
    sys.exit(main())
