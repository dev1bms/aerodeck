#!/usr/bin/env python3
"""K43: how good is each height the app can read, measured against the simulator's true height.

    python3 analytics/height_sources.py DIR        (DIR = the --out folder of `aerodeck sitl --only estimate`)

Reads DIR/estimate.csv (every height-related message with its arrival time) and DIR/estimate_phases.csv, writes
DIR/height_sources.txt and prints it. Sources:
  baro      GLOBAL_POSITION_INT.relative_alt: the raw barometer without GPS (what the app uses today)
  app       the flight loop's median of the last 5 baro readings (hf in fly_keys.py / FlightLoop.swift)
  ekf       VFR_HUD.alt once DEV_OPTIONS has value 2: the controller's own EKF height (current_loc.alt)
  truth     SIM_STATE.alt minus the ground, from the simulator itself (never sent by a real aircraft)
Times are arrival times at the stand-in bridge, so the delay of the Wi-Fi link of the real aircraft is not in them.
"""
import csv
import math
import statistics as st
import sys
from bisect import bisect_left
from pathlib import Path

d = Path(sys.argv[1])
rows = [(float(r["t"]), int(r["message"]), float(r["value"]), float(r["second"])) for r in csv.DictReader(open(d / "estimate.csv"))]
phases = [(float(t), n.strip().replace(", ", " ")) for t, n in (line.split(",", 1) for line in open(d / "estimate_phases.csv").read().splitlines()[1:])]
out = []


def say(s=""):
    out.append(s)


def window(name):
    for i, (t, n) in enumerate(phases):
        if n == name or n.startswith(name):
            return t, phases[i + 1][0] if i + 1 < len(phases) else rows[-1][0]
    return None


def of(msg, a=None, b=None):
    return [r for r in rows if r[1] == msg and (a is None or a <= r[0] < b)]


truth_rows = of(108)
tt = [r[0] for r in truth_rows]
g = window("ground DEV_OPTIONS 2")
ground = st.median(r[2] for r in of(108, *g))


def truth(t, field=2):
    i = bisect_left(tt, t)
    if i <= 0 or i >= len(tt):
        return None
    a, b = truth_rows[i - 1], truth_rows[i]
    f = (t - a[0]) / (b[0] - a[0]) if b[0] > a[0] else 0
    v = a[field] + f * (b[field] - a[field])
    return v - ground if field == 2 else v


def stats(errs):
    if not errs:
        return "-"
    m = st.mean(errs)
    sd = st.pstdev(errs)
    rms = math.sqrt(sum(e * e for e in errs) / len(errs))
    return f"mean {m:+.3f}  sd {sd:.3f}  rms {rms:.3f}  max|e| {max(abs(e) for e in errs):.3f}  (n {len(errs)})"


# The app's median of 5 over the baro readings, as the flight loop computes it.
baro = of(33)
app = []
hist = []
for r in baro:
    hist.append(r[2])
    del hist[:-5]
    app.append((r[0], 33, sorted(hist)[len(hist) // 2], 0.0))
dev2 = window("ground DEV_OPTIONS 2")[0]
ekf = [r for r in of(74) if r[0] >= dev2 + 0.5]
sources = {"baro": baro, "app": app, "ekf": ekf}

fly = (window("hover")[0], window("landing")[0])
say(f"K43 height sources, measured in SITL ({d.name}). Ground = median SIM_STATE alt at rest; heights in metres.")
say(f"Phases: " + ", ".join(f"{n} @{t:.1f}s" for t, n in phases))
say()
say("1. Update rate in flight (arrival at the bridge; the app asks for 10 Hz)")
for name, msg in [("GLOBAL_POSITION_INT (baro height)", 33), ("VFR_HUD (EKF height with DEV_OPTIONS 2, EKF climb)", 74),
                  ("NAV_CONTROLLER_OUTPUT (alt_error)", 62), ("SIM_STATE (truth, rig only)", 108)]:
    ts = [r[0] for r in of(msg, *fly)]
    if len(ts) < 2:
        say(f"   {name}: {len(ts)} messages")
        continue
    gaps = sorted(b - a for a, b in zip(ts, ts[1:]))
    say(f"   {name}: {len(ts) / (fly[1] - fly[0]):.1f} per s; interval median {1000 * gaps[len(gaps) // 2]:.0f} ms, "
        f"95% {1000 * gaps[int(len(gaps) * 0.95)]:.0f} ms, longest {1000 * gaps[-1]:.0f} ms")
say()

g0 = window("ground DEV_OPTIONS")
say("2. On the ground before arming (only the scatter counts: both heights are zeroed again at arming)")
for name, msg, w in [("baro", 33, g0), ("VFR_HUD.alt, DEV_OPTIONS as started", 74, g0), ("baro", 33, g), ("VFR_HUD.alt, DEV_OPTIONS 2", 74, g)]:
    v = [r[2] for r in of(msg, *w)]
    say(f"   {name:36s} mean {st.mean(v):+8.3f}  sd {st.pstdev(v):.3f}  min {min(v):+.3f}  max {max(v):+.3f}  (n {len(v)})")
say()

say("3. Error against the true height (value - truth at the same moment)")
for ph in ["hover", "climb", "hover high", "descend", "hover low", "barometer +0.6 m", "barometer right again"]:
    w = window(ph)
    if not w:
        continue
    say(f"   {ph}:")
    for name, src in sources.items():
        errs = [r[2] - truth(r[0]) for r in src if w[0] <= r[0] < w[1] and truth(r[0]) is not None]
        say(f"      {name:5s} {stats(errs)}")
say()

say("4. Delay: the shift d that best lines the source up with the truth, h_source(t) ~ h_true(t - d),")
say("   over the climb, the hover high, the descent and the hover low (no barometer glitch)")
lw = (window("climb")[0], window("hover low")[1])
for name, src in sources.items():
    pts = [r for r in src if lw[0] <= r[0] < lw[1]]
    best = None
    for k in range(0, 151):
        dl = k / 100
        errs = [r[2] - truth(r[0] - dl) for r in pts if truth(r[0] - dl) is not None]
        rms = math.sqrt(sum(e * e for e in errs) / len(errs))
        if best is None or rms < best[1]:
            best = (dl, rms)
        if k == 0:
            r0 = rms
    say(f"      {name:5s} best d = {1000 * best[0]:4.0f} ms (rms {best[1]:.3f} m; with no shift {r0:.3f} m)")
for name, msg in [("EKF climb rate (VFR_HUD.climb)", 74), ("GLOBAL_POSITION_INT vz", 33)]:
    pts = [r for r in of(msg, *lw)]
    best = None
    for k in range(0, 151):
        dl = k / 100
        errs = [r[3] - truth(r[0] - dl, 3) for r in pts if truth(r[0] - dl, 3) is not None]
        rms = math.sqrt(sum(e * e for e in errs) / len(errs))
        if best is None or rms < best[1]:
            best = (dl, rms)
    say(f"      {name}: best d = {1000 * best[0]:.0f} ms (rms {best[1]:.3f} m/s)")
say()

say("5. The simulated barometer reads 0.6 m too high for 6 s (SIM_BARO_GLITCH), height hold on")
for ph in ["barometer +0.6 m", "barometer right again"]:
    w = window(ph)
    if not w:
        continue
    def at(src, t):
        p = [r for r in src if r[0] <= t]
        return p[-1][2] if p else float("nan")
    t0, t1 = w[0], w[1] - 0.05
    tr = [truth(r[0]) for r in truth_rows if w[0] <= r[0] < w[1]]
    say(f"   {ph}: true height {truth(t0):+.2f} -> {truth(t1):+.2f} (lowest {min(tr):+.2f}, highest {max(tr):+.2f}); "
        f"baro {at(baro, t0):+.2f} -> {at(baro, t1):+.2f}; ekf {at(ekf, t0):+.2f} -> {at(ekf, t1):+.2f}")
say()

say("6. NAV_CONTROLLER_OUTPUT.alt_error (target - estimate) in the hovers: not a height, a controller error")
for ph in ["hover", "hover high", "hover low"]:
    w = window(ph)
    v = [r[2] for r in of(62, *w)]
    if v:
        say(f"   {ph:10s} mean {st.mean(v):+.3f}  sd {st.pstdev(v):.3f}  max|v| {max(abs(x) for x in v):.3f}")

text = "\n".join(out) + "\n"
(d / "height_sources.txt").write_text(text)
print(text)
