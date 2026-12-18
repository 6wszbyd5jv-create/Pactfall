#!/usr/bin/env python3
"""Bundles the server scripts with a small Roblox mock so the real GameService runs headless
in the luau CLI, on a virtual clock.

    python3 tests/sim/bundle.py && luau /tmp/pactfall_sim.luau

The scenario lives in tests/sim/scenario.luau; the mock in tests/sim/mock.luau.
"""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = sys.argv[1] if len(sys.argv) > 1 else "/tmp/pactfall_sim.luau"
SCENARIO = sys.argv[2] if len(sys.argv) > 2 else "tests/sim/scenario.luau"

def files():
    for base in ("src/shared", "src/server"):
        for dirpath, _, names in os.walk(os.path.join(ROOT, base)):
            for n in sorted(names):
                if n.endswith(".luau"):
                    yield os.path.relpath(os.path.join(dirpath, n), ROOT)

def wrap(rel):
    src = open(os.path.join(ROOT, rel), encoding="utf-8").read()
    src = re.sub(r"^export type ", "type ", src, flags=re.M)
    src = re.sub(r"^--!\w+.*$", "", src, flags=re.M)
    return (f"__files[{rel!r}] = function(script: any, game: any, workspace: any, task: any, Instance: any, "
            f"Enum: any, Color3: any, warn: any, require: any, print: any)\n{src}\nend\n")

parts = ["--!nocheck\nlocal __files = {}\n"]
for rel in files():
    if rel.endswith("Geometry.luau") or rel.endswith("Europe1900.luau"):
        continue  # big and unused here
    parts.append(wrap(rel))
for extra in ("tests/sim/mock.luau", SCENARIO):
    parts.append(open(os.path.join(ROOT, extra), encoding="utf-8").read())
open(OUT, "w", encoding="utf-8").write("\n".join(parts))
print("wrote", OUT)
