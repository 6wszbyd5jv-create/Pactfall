#!/bin/sh
# Runs the real GameService headless against a Roblox mock, one scenario per process.
#   sh tests/sim/run.sh [path/to/luau]
set -e
LUAU="${1:-luau}"
cd "$(dirname "$0")/../.."
python3 tests/sim/bundle.py /tmp/pactfall_sim.luau >/dev/null
for s in public gunboat queue reserved lobby; do
	"$LUAU" /tmp/pactfall_sim.luau -a "$s"
done
