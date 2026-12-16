"""Generates the Fivefold blitz map: an original 5-power board drawn as two triangles of
rivals that share a hinge power.

The map is defined by one seed point per province (plus impassable mountain seeds). A
Voronoi diagram of the seeds gives every province's shape, and shared borders give the
adjacency, so the graph and the drawing can never disagree. Borders are then roughened
with deterministic midpoint displacement so the board doesn't look like a crystal.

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

W, H = 280.0, 210.0  # board size in studs before centring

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
    ("WON", "The Deep", 7, 99, S, False, None),
    ("GRS", "Grey Sea", 85, 6, S, False, None),
    ("CHN", "The Sound", 82, 62, S, False, None),
    ("MST", "Mist Strait", 59, 123, S, False, None),
    ("WOC", "Far Ocean", 2, 176, S, False, None),
    ("OSG", "Ostra Bay", 106, 126, S, False, None),
    ("SUS", "Sunset Sea", 63, 200, S, False, None),
    ("NRW", "Cold Sea", 150, 2, S, False, None),
    ("FRS", "Frost Sea", 256, 12, S, False, None),
    ("MDW", "Middle Sea", 145, 190, S, False, None),
    ("MDE", "Ilvar Bay", 210, 203, S, False, None),
    ("EMB", "Ember Sea", 236, 140, S, False, None),
    # Norhaven: the island
    ("NHV", "Norhaven", 24, 24, L, True, "NOR"),
    ("SKA", "Skarnes", 40, 55, L, True, "NOR"),
    ("HOL", "Holmvik", 25, 75, L, True, "NOR"),
    ("KRK", "Kirkby", 41, 98, L, True, None),
    # The west
    ("WMR", "Westmarch", 111, 42, L, False, None),
    ("OST", "Ostra", 111, 82, L, True, None),
    ("MOR", "Moorland", 137, 58, L, False, None),
    ("MRW", "Marrowdale", 132, 91, L, False, None),
    ("ESK", "Eskdale", 104, 110, L, True, None),
    ("THW", "Thornwick", 119, 115, L, True, None),
    # Aurelia: the peninsula
    ("BRE", "Brenmoor", 132, 140, L, False, None),
    ("CAS", "Castelle", 95, 158, L, True, "AUR"),
    ("VIN", "Vinara", 129, 157, L, True, "AUR"),
    ("AUR", "Aurel", 108, 182, L, True, "AUR"),
    ("SOL", "Solenne", 119, 198, L, True, None),
    # Volskaya: landlocked
    ("SKR", "Skerra", 143, 36, L, False, None),
    ("KOR", "Korvet", 174, 25, L, False, None),
    ("KRA", "Kravets", 155, 55, L, True, "VOL"),
    ("VOL", "Volsk", 180, 79, L, True, "VOL"),
    ("ZEM", "Zemlya", 154, 98, L, True, "VOL"),
    ("DUN", "Dunholm", 151, 121, L, False, None),
    # The north cape
    ("TRN", "Tarnholm", 201, 23, L, True, None),
    ("KSR", "Kesra", 198, 53, L, False, None),
    # Meridia: the long eastern empire, the hinge
    ("NPT", "Northport", 240, 30, L, True, "MER"),
    ("BEL", "Belozem", 269, 64, L, False, None),
    ("MER", "Meridia", 251, 72, L, True, "MER"),
    ("EGT", "Eastgate", 216, 97, L, True, "MER"),
    ("YAR", "Yarvik", 273, 93, L, False, None),
    ("SPT", "Southport", 231, 107, L, True, "MER"),
    # The south
    ("EMK", "Eastmark", 202, 99, L, False, None),
    ("VRN", "Varnholt", 181, 118, L, True, None),
    ("TAV", "Tavrin", 168, 149, L, False, None),
    ("LWL", "Lowmere", 157, 165, L, False, None),
    ("GLN", "Glenmouth", 177, 189, L, True, None),
    ("ILV", "Ilvar", 198, 163, L, True, None),
    # Zahrani: the safe corner
    ("TAM", "Tamar", 262, 130, L, False, None),
    ("HAR", "Harim", 270, 157, L, True, None),
    ("QAS", "Qasr", 220, 185, L, True, "ZAH"),
    ("SAF", "Safir", 267, 163, L, True, "ZAH"),
    ("ZAH", "Zahra", 248, 196, L, True, "ZAH"),
]

MOUNTAINS = []

# Starting units: province -> "army" | "fleet"
START = {
    "NOR": {"NHV": "fleet", "SKA": "fleet", "HOL": "army"},
    "AUR": {"CAS": "army", "VIN": "army", "AUR": "fleet"},
    "MER": {"NPT": "fleet", "SPT": "fleet", "MER": "army", "EGT": "army"},
    "ZAH": {"ZAH": "army", "QAS": "fleet", "SAF": "army"},
    "VOL": {"KRA": "army", "VOL": "army", "ZEM": "army"},
}

CUTS = []

MIN_BORDER = 3.0  # shared borders shorter than this don't make provinces adjacent


def voronoi(seeds):
    pts = MultiPoint([Point(x, y) for x, y in seeds])
    frame = box(0, 0, W, H)
    cells = shapely.voronoi_polygons(pts, extend_to=frame)
    out = [None] * len(seeds)
    for cell in cells.geoms:
        cell = cell.intersection(frame)
        for i, (x, y) in enumerate(seeds):
            if out[i] is None and cell.contains(Point(x, y)):
                out[i] = cell
                break
    assert all(c is not None for c in out), "voronoi cell missing"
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
    cells = voronoi(pts)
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
    return round(x - W / 2, 1), round(y - H / 2, 1)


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
        lines.append('\t\t{ id = "%s", name = "%s", kind = "%s", stronghold = %s, home = %s, pos = { x = %s, y = %s } },'
                     % (p["id"], p["name"], p["kind"], "true" if p["sc"] else "false", home, x, y))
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
    lines.append("\t_features = {")
    for kind, x, y, r in feats:
        sx, sy = to_studs(x, y)
        lines.append('\t\t{ kind = "%s", x = %s, z = %s, r = %s },' % (kind, fmt(sx), fmt(sy), fmt(r)))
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
        ax.fill(xs, ys, color=(0.45, 0.42, 0.38))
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
        ax.add_patch(matplotlib.patches.Circle((x, y), r, color=(0.5, 0.46, 0.42) if kind == "peak" else (0.62, 0.58, 0.5), zorder=4))
        ax.plot(x, y, marker="^", ms=r * 2.4, color=(0.36, 0.33, 0.3), mec=(0.95, 0.95, 0.95), zorder=4)
    names = {sd[0]: sd[1] for sd in SEEDS}
    for pid, p in prov.items():
        x, y = p["label"]
        sea = p["kind"] == "sea"
        ax.text(x, y + 4, names[pid].upper() if sea else names[pid], ha="center", va="center",
                fontsize=8 if sea else 9, style="italic" if sea else "normal",
                color=(0.15, 0.3, 0.5) if sea else (0.18, 0.13, 0.09), weight="normal" if sea else "bold")
        if p["sc"]:
            # Strongholds: a big gold star, ringed in the owner's colour at the start.
            ring = colours[p["home"]] if p["home"] else (0.25, 0.2, 0.15)
            ax.plot(x, y - 3, marker="*", ms=24, color=(0.98, 0.8, 0.2), mec=ring, mew=2.2, zorder=5)
        unit = None
        for fid, units in START.items():
            if pid in units:
                unit = (fid, units[pid])
        if unit:
            ax.plot(x + 8, y - 3, marker="o" if unit[1] == "army" else "^", ms=10, color=colours[unit[0]], mec="k", zorder=6)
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
    shapes = rough_cells(prov, holes)
    for pid, p in prov.items():
        KINDS[pid] = p["kind"]
    feats = junction_features(prov, edges)
    carve(shapes, feats)
    for pid, p in prov.items():
        lab = shapes[pid].buffer(-1.5) if shapes[pid].area > 40 else shapes[pid]
        if lab.is_empty:
            lab = shapes[pid]
        c = polylabel(lab if lab.geom_type == "Polygon" else max(lab.geoms, key=lambda g: g.area), tolerance=0.5)
        p["label"] = (c.x, c.y)
    if not args.no_write:
        with open(os.path.join(args.out, "Fivefold.luau"), "w") as f:
            f.write(lua_def(prov, edges))
        with open(os.path.join(args.out, "FivefoldGeometry.luau"), "w") as f:
            f.write(lua_geometry(shapes, feats))
    if args.preview:
        os.makedirs(os.path.dirname(os.path.abspath(args.preview)), exist_ok=True)
        preview(prov, shapes, edges, args.preview, holes, feats)
    print("%d provinces, %d edges, %d corner peaks" % (len(prov), len(edges), len(feats)))


if __name__ == "__main__":
    sys.exit(main())
