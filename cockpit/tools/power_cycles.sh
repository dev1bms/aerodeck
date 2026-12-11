#!/bin/zsh
# Rehearsal of the A1 acceptance ("10 power-ups, found 10 times, each within 30 s") against the FAKE aircraft:
# the fake is switched on and off N times while one windowless session keeps looking.
#   tools/power_cycles.sh [N=10] [ON_SECONDS=6] [OFF_SECONDS=4]
# The fake reports a controller uptime of 18 s at the moment its ports open (about what the real bridge needs
# to join the Wi-Fi), so "running for X s" is the simulated time since power-up at the moment it was found.
# This measures the app's own retry loop only. The real aircraft adds Wi-Fi and name lookup: measure it with
# the app itself (appearances.csv), battery unplugged and plugged 10 times.
# Writes build/evidence/power-cycles/{watch.txt,summary.txt} and the session's outbound log.
set -e
cd "$(dirname "$0")/.."
N=${1:-10}; ON=${2:-6}; OFF=${3:-4}
OUT=build/evidence/power-cycles
rm -rf "$OUT"; mkdir -p "$OUT"
TOOL=../core/.build/debug/q450-tool
"$TOOL" watch --mav-port 15780 --http-port 18100 --seconds $((N * (ON + OFF) + OFF + 3)) --log-dir "$OUT" --quiet > "$OUT/watch.txt" 2>&1 &
WATCH=$!
for i in $(seq 1 "$N"); do
  python3 -c "import time; time.sleep($OFF)"
  "$TOOL" fake --scenario bench --mav-port 15780 --http-port 18100 --seconds "$ON" >/dev/null 2>&1 || true
done
wait "$WATCH" || true
python3 - "$OUT/watch.txt" "$N" > "$OUT/summary.txt" <<'PY'
import re, sys
lines = open(sys.argv[1]).read().splitlines(); n = int(sys.argv[2])
looking = [float(m.group(1)) for l in lines if (m := re.search(r"found .* after ([0-9.]+) s of looking", l))]
uptime = [float(m.group(1)) for l in lines if (m := re.search(r"controller heard, running for ([0-9.]+) s", l))]
print(f"power-ups of the fake: {n}")
print(f"found: {len(looking)}   flight controller heard: {len(uptime)}")
if uptime:
    print(f"simulated seconds since power-up when the controller was heard: min {min(uptime):.1f}  max {max(uptime):.1f}")
    print(f"within 30 s: {sum(u <= 30 for u in uptime)} of {n}")
print("outbound: " + next((l for l in lines if l.startswith(("CLEAN", "VIOLATION"))), "no audit line"))
PY
cat "$OUT/summary.txt"
