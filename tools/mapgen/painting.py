#!/usr/bin/env python3
"""Builds the lobby's painted wall map of the Fivefold: whole countries only, no provinces.

Every land province is given to the nearest power (fewest land steps from one of its homes,
then straight-line distance), the provinces of each power are merged into one country shape,
smoothed a little and cut into triangles. Writes src/shared/Maps/FivefoldPainting.luau:

    width, height = the board's size, which the painting fills
    countries = { { id, tris = {x1,z1,x2,z2,x3,z3,...}, label = {x, z}, size } }
    shallows  = tris of a pale band of sea along every coast
    coast     = list of flat x,z polylines around the land
    borders   = list of flat x,z polylines between two countries
    mountains = tris of the mountain massif
    peaks     = flat x,z list of painted peaks on the massif

Coordinates are board studs (x, z), the same as FivefoldGeometry.

    pip install "shapely>=2.1"
    python3 tools/mapgen/painting.py [--preview out.png]
"""
import collections
import math
import os
import re
import sys

import shapely
import numpy as np
from shapely.geometry import LineString, MultiLineString, MultiPolygon, Polygon
from shapely.ops import linemerge, unary_union

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
MAP = os.path.join(ROOT, "src", "shared", "Maps", "Fivefold.luau")
GEO = os.path.join(ROOT, "src", "shared", "Maps", "FivefoldGeometry.luau")
OUT = os.path.join(ROOT, "src", "shared", "Maps", "FivefoldPainting.luau")

SIMPLIFY = 0.7  # studs; the painting is about 1/7 of the board's size
SMOOTH = 1.2  # open/close radius that rounds off tiny jags
SHALLOWS = 5.0  # width of the pale sea band along the coast


def parse_map():
    text = open(MAP).read()
    provinces = {}
    for m in re.finditer(r'\{ id = "(\w+)", name = "([^"]+)", kind = "(\w+)", stronghold = \w+, home = (?:"(\w+)"|nil), pos = \{ x = ([-\d.]+), y = ([-\d.]+) \}', text):
        provinces[m.group(1)] = {
            "name": m.group(2),
            "kind": m.group(3),
            "home": m.group(4),
            "pos": (float(m.group(5)), float(m.group(6))),
        }
    factions = re.findall(r'\{ id = "(\w+)", name = "([^"]+)", color', text)
    edges = re.findall(r'\{ "(\w+)", "(\w+)", "(\w+)" \}', text)
    return provinces, dict(factions), edges


def parse_tris(body):
    nums = [float(v) for v in body.split(",") if v.strip()]
    return [((nums[i], nums[i + 1]), (nums[i + 2], nums[i + 3]), (nums[i + 4], nums[i + 5])) for i in range(0, len(nums) - 5, 6)]


def parse_geometry():
    text = open(GEO).read()
    shapes = {}
    for m in re.finditer(r"^\t(\w+) = \{ tris = \{([^}]*)\}", text, re.M):
        shapes[m.group(1)] = parse_tris(m.group(2))
    mountains = [parse_tris(m.group(1)) for m in re.finditer(r"\{ tris = \{([^}]*)\}", text[text.find("_mountains"):text.find("_features")])]
    return shapes, mountains


def union_of(tris):
    polys = [Polygon(t) for t in tris if Polygon(t).area > 1e-6]
    return unary_union([p.buffer(0.02) for p in polys]).buffer(-0.02)


def assign(provinces, edges):
    land = {k for k, p in provinces.items() if p["kind"] != "sea"}
    nbrs = collections.defaultdict(set)
    for a, b, kind in edges:
        if a in land and b in land:
            nbrs[a].add(b)
            nbrs[b].add(a)
    homes = collections.defaultdict(list)
    for k, p in provinces.items():
        if p["home"]:
            homes[p["home"]].append(k)
    owner = {}
    for k in land:
        best = None
        for f, hs in homes.items():
            # land steps from the nearest home (BFS), then distance to the nearest home
            seen, frontier, steps = set(hs), set(hs), 0
            while k not in seen and frontier:
                frontier = {n for q in frontier for n in nbrs[q]} - seen
                seen |= frontier
                steps += 1
            if k not in seen:
                steps = 99
            px, pz = provinces[k]["pos"]
            dist = min(math.hypot(px - provinces[h]["pos"][0], pz - provinces[h]["pos"][1]) for h in hs)
            key = (steps, dist, f)
            if best is None or key < best[0]:
                best = (key, f)
        owner[k] = best[1]
    return owner


def polys_of(geom):
    if geom.is_empty:
        return []
    if isinstance(geom, Polygon):
        return [geom]
    if isinstance(geom, MultiPolygon):
        return list(geom.geoms)
    return [g for g in getattr(geom, "geoms", []) if isinstance(g, Polygon)]


def triangulate(geom):
    out = []
    for poly in polys_of(geom):
        if poly.area < 0.5:
            continue
        # constrained Delaunay: well-shaped triangles, so no long slivers that show as seams
        for t in shapely.constrained_delaunay_triangles(poly).geoms:
            if t.area > 1e-3:
                out.append(tuple(t.exterior.coords[:3]))
    return out


def lines_of(geom):
    if geom.is_empty:
        return []
    if isinstance(geom, LineString):
        return [geom]
    if isinstance(geom, MultiLineString):
        merged = linemerge(geom)
        return lines_of(merged) if not isinstance(merged, MultiLineString) else list(merged.geoms)
    out = []
    for g in getattr(geom, "geoms", []):
        out += lines_of(g)
    return out


def label_point(poly):
    """The point deepest inside the country's biggest piece (a coarse pole of inaccessibility)."""
    minx, miny, maxx, maxy = poly.bounds
    best, bestd = poly.representative_point(), -1
    step = max(maxx - minx, maxy - miny) / 40
    boundary = poly.exterior
    y = miny
    while y <= maxy:
        x = minx
        while x <= maxx:
            from shapely.geometry import Point

            p = Point(x, y)
            if poly.contains(p):
                d = boundary.distance(p)
                if d > bestd:
                    best, bestd = p, d
            x += step
        y += step
    return best, bestd


def peaks_in(geom, step=5.0):
    """Painted peaks scattered over the massif, on a staggered grid, at least 2 studs inside."""
    from shapely.geometry import Point

    out = []
    minx, miny, maxx, maxy = geom.bounds
    row, y = 0, miny
    while y <= maxy:
        x = minx + (step / 2 if row % 2 else 0)
        while x <= maxx:
            p = Point(x, y)
            if geom.contains(p) and geom.boundary.distance(p) > 1.2:
                out.append((x, y))
            x += step
        y += step * 0.8
        row += 1
    return out


def build():
    provinces, factions, edges = parse_map()
    shapes, mountain_tris = parse_geometry()
    owner = assign(provinces, edges)

    raw = {}
    for f in factions:
        tris = [t for k, o in owner.items() if o == f for t in shapes.get(k, [])]
        raw[f] = union_of(tris)
    land_raw = unary_union(list(raw.values()))
    land = land_raw.buffer(SMOOTH).buffer(-2 * SMOOTH).buffer(SMOOTH).simplify(SIMPLIFY)
    land = unary_union([p for p in polys_of(land) if p.area > 2])

    countries = {}
    for f, g in raw.items():
        # smooth each country, then clip to the smoothed land so coasts line up exactly
        g = g.buffer(SMOOTH).buffer(-SMOOTH).simplify(SIMPLIFY).intersection(land)
        countries[f] = g
    # remove overlaps from the buffering: earlier countries keep the contested sliver
    taken = None
    for f in factions:
        if taken is not None:
            countries[f] = countries[f].difference(taken)
        taken = countries[f] if taken is None else unary_union([taken, countries[f]])

    borders = []
    keys = list(factions)
    for i, a in enumerate(keys):
        for b in keys[i + 1 :]:
            shared = countries[a].buffer(0.3).intersection(countries[b].buffer(0.3))
            if shared.is_empty:
                continue
            line = countries[a].boundary.intersection(countries[b].buffer(0.35))
            for ln in lines_of(line):
                if ln.length > 1.5:
                    borders.append(ln.simplify(SIMPLIFY))

    coast = [ln.simplify(SIMPLIFY) for poly in polys_of(land) for ln in [poly.exterior] + list(poly.interiors)]
    shallows = land.buffer(SHALLOWS, join_style=1).simplify(SIMPLIFY).difference(land)
    mountains = unary_union([union_of(t) for t in mountain_tris]).buffer(0.6).buffer(-0.6).simplify(SIMPLIFY)

    xs = [p[0] for tris in shapes.values() for t in tris for p in t]
    zs = [p[1] for tris in shapes.values() for t in tris for p in t]
    size = (2 * max(abs(min(xs)), abs(max(xs))), 2 * max(abs(min(zs)), abs(max(zs))))
    data = {"size": size, "countries": [], "shallows": triangulate(shallows), "coast": coast, "borders": borders, "mountains": triangulate(mountains), "peaks": peaks_in(mountains)}
    for f in factions:
        pieces = sorted(polys_of(countries[f]), key=lambda p: -p.area)
        at, depth = label_point(pieces[0])
        data["countries"].append({"id": f, "name": factions[f], "tris": triangulate(countries[f]), "label": (at.x, at.y), "size": depth, "geom": countries[f]})
    return data


def fmt(v):
    s = f"{v:.1f}"
    return "0" if s in ("-0.0", "0.0") else s.rstrip("0").rstrip(".")


def flat_tris(tris):
    return ",".join(fmt(c) for t in tris for p in t for c in p)


def flat_line(ln):
    return ",".join(fmt(c) for p in ln.coords for c in p)


def write(data):
    lines = [
        "-- GENERATED by tools/mapgen/painting.py -- the lobby's painted map: whole countries only.",
        "-- tris: flat list x1,z1,x2,z2,x3,z3,...  lines: flat x,z lists. Board studs, like FivefoldGeometry.",
        "return {",
        f"\twidth = {fmt(data['size'][0])},",
        f"\theight = {fmt(data['size'][1])},",
        "\tcountries = {",
    ]
    for c in data["countries"]:
        lines.append(f'\t\t{{ id = "{c["id"]}", name = "{c["name"]}", label = {{ x = {fmt(c["label"][0])}, z = {fmt(c["label"][1])} }}, size = {fmt(c["size"])}, tris = {{{flat_tris(c["tris"])}}} }},')
    lines.append("\t},")
    lines.append(f'\tshallows = {{{flat_tris(data["shallows"])}}},')
    lines.append(f'\tmountains = {{{flat_tris(data["mountains"])}}},')
    lines.append(f'\tpeaks = {{{",".join(fmt(c) for p in data["peaks"] for c in p)}}},')
    for key in ("coast", "borders"):
        lines.append(f"\t{key} = {{")
        for ln in data[key]:
            lines.append(f"\t\t{{{flat_line(ln)}}},")
        lines.append("\t},")
    lines.append("}")
    open(OUT, "w").write("\n".join(lines) + "\n")


def preview(data, path):
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    colors = {"NOR": (70, 120, 200), "AUR": (80, 160, 80), "MER": (215, 175, 50), "ZAH": (205, 95, 55), "VOL": (150, 85, 170)}
    parch = np.array((214, 196, 156)) / 255
    fig, ax = plt.subplots(figsize=(13, 10))
    ax.set_facecolor((0.36, 0.48, 0.5))
    for t in data["shallows"]:
        ax.fill(*zip(*t), color=(0.5, 0.62, 0.6), lw=0)
    for c in data["countries"]:
        col = parch * 0.6 + np.array(colors[c["id"]]) / 255 * 0.4
        for t in c["tris"]:
            ax.fill(*zip(*t), color=col, lw=0.2, ec=col)
        ax.text(c["label"][0], c["label"][1], c["name"].upper(), ha="center", va="center", fontsize=8 + c["size"] * 0.6, family="serif", color=(0.25, 0.17, 0.1))
    for t in data["mountains"]:
        ax.fill(*zip(*t), color=(0.55, 0.47, 0.38), lw=0)
    for x, z in data["peaks"]:
        ax.fill([x - 3, x, x + 3], [z + 2, z - 3, z + 2], color=(0.42, 0.34, 0.27), lw=0)
    for ln in data["coast"]:
        ax.plot(*ln.xy, color=(0.3, 0.22, 0.14), lw=1.2)
    for ln in data["borders"]:
        ax.plot(*ln.xy, color=(0.45, 0.2, 0.12), lw=1.4, ls=(0, (4, 2)))
    ax.set_aspect("equal")
    ax.invert_yaxis()
    w, h = data["size"]
    ax.set_xlim(-w / 2, w / 2)
    ax.set_ylim(h / 2, -h / 2)
    fig.savefig(path, dpi=80, bbox_inches="tight")


if __name__ == "__main__":
    d = build()
    write(d)
    n = sum(len(c["tris"]) for c in d["countries"])
    print(f"countries {n} tris, shallows {len(d['shallows'])}, mountains {len(d['mountains'])}, peaks {len(d['peaks'])}, coast {len(d['coast'])} lines / {sum(len(l.coords) for l in d['coast'])} pts, borders {len(d['borders'])} lines / {sum(len(l.coords) for l in d['borders'])} pts")
    for c in d["countries"]:
        print(f"  {c['name']}: area {c['geom'].area:.0f}, label {c['label'][0]:.0f},{c['label'][1]:.0f} depth {c['size']:.1f}")
    if "--preview" in sys.argv:
        preview(d, sys.argv[sys.argv.index("--preview") + 1])
