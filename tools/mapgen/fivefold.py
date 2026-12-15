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
# id, name, colour, adjective
POWERS = [
    ("NOR", "Norhaven", (70, 120, 200)),     # A, north-west: sea kingdom of fjords and fleets
    ("AUR", "Aurelia", (80, 160, 80)),       # B, south-west: farming kingdom, armies
    ("MER", "Meridia", (215, 175, 50)),      # H, centre: merchant republic, the hinge
    ("ZAH", "Zahrani", (205, 95, 55)),       # D, south-east: desert sultanate
    ("VOL", "Volskaya", (150, 85, 170)),     # E, north-east: steppe empire
]

# Provinces ---------------------------------------------------------------------------
# The board is mirror-symmetric left/right and top/bottom, apart from the two weak links
# (a sea strait in the north, a mountain pass in the south) and Meridia's capital. The
# north-west quarter is written out; the other quarters are mirrored from it.
# id, name, x, y, kind ("land" or "sea"; coasts are found automatically), stronghold, home
L, S = "land", "sea"

# north-west quarter: (id, name, x, y, kind, stronghold, home role)
# home roles: "A" = north-west power; mirrored to B (south-west), E (north-east), D (south-east)
QUARTER = [
    ("GRB", "Grey Bight", 64, 5, S, False, None),
    ("WON", "Hollow Sea", 5, 52, S, False, None),
    ("FRO", "Frostmark", 12, 12, L, True, None),
    ("NHV", "Norhaven", 38, 34, L, True, "A"),
    ("SKA", "Skarnes", 86, 24, L, True, "A"),
    ("HOL", "Holmvik", 26, 72, L, True, "A"),
    ("TIN", "Tindal", 68, 57, L, False, None),
    ("SKR", "Skerra", 120, 33, L, False, None),
    ("OST", "Ostra", 56, 82, L, True, None),
    ("RAV", "Ravnsund", 100, 82, L, False, None),
]
# mirrored names: id -> (south-west, north-east, south-east)
MIRROR = {
    "GRB": (("SUB", "Sunset Bight"), ("ICB", "Ice Bight"), ("EMB", "Ember Bight")),
    "WON": (("MIS", "Sea of Mists"), ("WHS", "White Sea"), ("SFS", "Saffron Sea")),
    "FRO": (("SOL", "Solenne"), ("YAR", "Yarvik"), ("IMR", "Imra")),
    "NHV": (("AUR", "Aurel"), ("VOL", "Volsk"), ("ZAH", "Zahra")),
    "SKA": (("VIN", "Vinara"), ("KRA", "Kravets"), ("QAS", "Qasr")),
    "HOL": (("CAS", "Castelle"), ("ZEM", "Zemlya"), ("SAF", "Safir")),
    "TIN": (("BRE", "Brenmoor"), ("OGR", "Ostrog"), ("HAR", "Harim")),
    "SKR": (("LYS", "Lysande"), ("KOR", "Korvet"), ("SEB", "Sebha")),
    "OST": (("THW", "Thornwick"), ("KSR", "Kesra"), ("ILV", "Ilvar")),
    "RAV": (("COR", "Corvel"), ("RIV", "Rivensk"), ("TAV", "Tavrin")),
}
ROLE = {"A": "NOR", "B": "AUR", "E": "VOL", "D": "ZAH"}
# west half of the middle row (mirrored to the east)
ROW = [
    ("WMR", "Westmarch", 8, 105, L, False, None, ("BEL", "Belozem")),
    ("OSG", "Gulf of Ostra", 72, 105, S, False, None, ("KSG", "Gulf of Kesra")),
    ("MRW", "Marrowdale", 94, 105, L, True, None, ("VRN", "Varnholt")),
    ("WMD", "Westmead", 108, 105, L, False, None, ("EMD", "Eastmead")),
    ("WGT", "Westgate", 122, 105, L, True, "MER", ("EGT", "Eastgate")),
]
# the middle column, top to bottom
COLUMN = [
    ("NRW", "The Narrows", 140, 6, S, False, None),
    ("NPT", "Northport", 140, 39, L, True, "MER"),
    ("MER", "Meridia", 140, 171, L, True, "MER"),
    ("MID", "Middle Sea", 140, 204, S, False, None),
]


def expand():
    out = []
    for (pid, name, x, y, kind, sc, role) in QUARTER:
        out.append((pid, name, x, y, kind, sc, ROLE[role] if role else None))
        for (mid, mname), (mx, my), r in zip(MIRROR[pid], [(x, H - y), (W - x, y), (W - x, H - y)], ["B", "E", "D"]):
            out.append((mid, mname, mx, my, kind, sc, ROLE[r] if role else None))
    for (pid, name, x, y, kind, sc, home, (mid, mname)) in ROW:
        out.append((pid, name, x, y, kind, sc, home))
        out.append((mid, mname, W - x, y, kind, sc, home))
    out += COLUMN
    return out


SEEDS = expand()

# Impassable mountains on either side of the pass: cells that are not provinces.
MOUNTAINS = []

# Starting units: province -> "army" | "fleet"
START = {
    "NOR": {"NHV": "army", "SKA": "fleet", "HOL": "army"},
    "AUR": {"AUR": "army", "VIN": "fleet", "CAS": "army"},
    "MER": {"NPT": "fleet", "MER": "fleet", "WGT": "army", "EGT": "army"},
    "ZAH": {"ZAH": "army", "QAS": "fleet", "SAF": "army"},
    "VOL": {"VOL": "army", "KRA": "fleet", "ZEM": "army"},
}

# Edges to remove even though the cells touch (rivers, cliffs). Keep this list short.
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
            rough = 0.08 if kinds == {"sea"} else (0.26 if "sea" in kinds or "mtn" in kinds else 0.16)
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


def lua_geometry(shapes):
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
    lines.append("}")
    return "\n".join(lines) + "\n"


def preview(prov, shapes, edges, path, holes):
    import matplotlib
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
    for pid, p in prov.items():
        x, y = p["label"]
        label = pid + ("*" if p["sc"] else "")
        ax.text(x, y, label, ha="center", va="center", fontsize=8, weight="bold" if p["sc"] else "normal")
        unit = None
        for fid, units in START.items():
            if pid in units:
                unit = (fid, units[pid])
        if unit:
            ax.plot(x, y - 5, marker="o" if unit[1] == "army" else "^", ms=9, color=colours[unit[0]], mec="k")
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
        lab = shapes[pid].buffer(-1.5) if shapes[pid].area > 40 else shapes[pid]
        if lab.is_empty:
            lab = shapes[pid]
        c = polylabel(lab if lab.geom_type == "Polygon" else max(lab.geoms, key=lambda g: g.area), tolerance=0.5)
        p["label"] = (c.x, c.y)
    if not args.no_write:
        with open(os.path.join(args.out, "Fivefold.luau"), "w") as f:
            f.write(lua_def(prov, edges))
        with open(os.path.join(args.out, "FivefoldGeometry.luau"), "w") as f:
            f.write(lua_geometry(shapes))
    if args.preview:
        os.makedirs(os.path.dirname(os.path.abspath(args.preview)), exist_ok=True)
        preview(prov, shapes, edges, args.preview, holes)
    print("%d provinces, %d edges" % (len(prov), len(edges)))


if __name__ == "__main__":
    sys.exit(main())
