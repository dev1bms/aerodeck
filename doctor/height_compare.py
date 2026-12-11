#!/usr/bin/env python3
"""K43 ground comparison, props off and disarmed: the barometer against the controller's own height estimate.

Read only: it never arms, never changes a mode and never writes a parameter. It asks the controller to send three
messages ten times a second (MAV_CMD_SET_MESSAGE_INTERVAL, as AeroDeck does; it lasts until the controller restarts)
and records them:
  - SCALED_PRESSURE (29)        -> "baro": height from the pressure alone, from the first second of the run
  - GLOBAL_POSITION_INT (33)    -> "app": relative_alt, what AeroDeck and fly_keys.py read today (indoors the barometer, D82)
  - VFR_HUD (74)                -> "ekf": the controller's own estimate, only when DEV_OPTIONS has value 2; otherwise 0.00
Positions (latitude, longitude) are never read or written.

During the run press Enter and type the true height of the aircraft above its starting place in metres (measured with
a tape: on the floor 0, on a table, held at a mark on the wall). Each entry starts a new step; hold each step still for
about 10 s. Typing q ends the run. Suggested steps: 0 (2 min still), 0.75, 0, 1.50, 0, then 0 again for 5 min.

  height_compare.py HOST [--port 5760] [--seconds 900] [--out FILE.csv]
  height_compare.py --report FILE.csv        summary only, from a saved run

Before running on the aircraft: propellers OFF, the aircraft disarmed, the battery connected; nothing spins.
Transport is the system `nc`, like mav_params.py (this Mac refuses Python's own sockets on the local network).
"""
import argparse, math, os, select, struct, sys, time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bridge", "tools"))
import mav_params as mp  # noqa: E402

mp.EXTRA.update({29: 115, 33: 104, 74: 20, 76: 152, 77: 143})


def ask_rate(L, fc, msgid, hz):
    # COMMAND_LONG 76: param1..7 floats, command u16, target system, target component, confirmation
    L.send(76, struct.pack("<7fHBBB", float(msgid), 1e6 / hz, 0, 0, 0, 0, 0, 511, fc[0], fc[1], 0))


def record(a):
    L = mp.Link(a.host, a.port); t0 = time.time(); fc = None
    while time.time() - t0 < 8 and not fc:
        for s, c, m, p in L.recv():
            if m == 0 and c == 1: fc = (s, c)
    if not fc: sys.exit("no heartbeat from the flight controller")
    dev = None                                                   # read only: PARAM_REQUEST_READ (20) -> PARAM_VALUE (22)
    for _ in range(4):
        L.send(20, struct.pack("<hBB", -1, *fc) + mp.name16("DEV_OPTIONS")); t1 = time.time()
        while dev is None and time.time() - t1 < 1.5:
            for s, c, m, p in L.recv(0.1):
                if m == 22 and mp.pv(p)[0] == "DEV_OPTIONS": dev = int(mp.pv(p)[1])
        if dev is not None: break
    print("DEV_OPTIONS = %s: %s" % (dev, "the controller sends its own height (VFR_HUD.alt)" if dev is not None and dev & 2 else "VFR_HUD.alt stays 0.00 (no estimate)"))
    for m in (29, 33, 74): ask_rate(L, fc, m, 10)
    out = open(a.out, "w"); out.write("t,kind,value,second\n")
    out.write("0.000,param,%s,DEV_OPTIONS\n" % ("" if dev is None else dev))
    p0 = None; first = []; step = 0.0; armed_seen = False; end = time.time() + a.seconds; start = time.time()
    out.write("%.3f,true,%.3f,\n" % (0.0, step))
    print("recording %d s to %s; Enter then a height in m starts a step, q ends" % (a.seconds, a.out))
    while time.time() < end:
        for s, c, m, p in L.recv(0.05):
            if c != 1: continue
            t = time.time() - start
            if m == 0:
                base = p[6] if len(p) > 6 else 0
                if base & 128 and not armed_seen: armed_seen = True; print("WARNING: the controller says ARMED - this test is for a disarmed aircraft")
            elif m == 29 and len(p) >= 8:
                press = struct.unpack_from("<f", p, 4)[0]
                if press > 0:
                    if p0 is None and t > 0.5:                   # the start: the mean of 20 readings (2 s), not one
                        first.append(press)
                        if len(first) >= 20: p0 = sum(first) / len(first)
                    if p0: out.write("%.3f,baro,%.4f,\n" % (t, 44330.0 * (1 - (press / p0) ** (1 / 5.255))))
            elif m == 33 and len(p) >= 16:
                rel = struct.unpack_from("<i", p, 16)[0] / 1000.0 if len(p) >= 20 else None
                if rel is not None: out.write("%.3f,app,%.4f,\n" % (t, rel))
            elif m == 74:
                q = p + bytes(20 - len(p)) if len(p) < 20 else p
                alt, climb = struct.unpack_from("<ff", q, 8)
                out.write("%.3f,ekf,%.4f,%.4f\n" % (t, alt, climb))     # raw: the report takes the start away
        if select.select([sys.stdin], [], [], 0)[0]:
            line = sys.stdin.readline().strip()
            if line.lower() == "q": break
            try:
                step = float(line.replace(",", ".")); out.write("%.3f,true,%.3f,\n" % (time.time() - start, step))
                print("step: %.2f m at %.0f s" % (step, time.time() - start))
            except ValueError:
                print("type a height in metres, or q")
        out.flush()
    out.close(); L.close()
    report(a.out)


def report(path):
    rows = [l.strip().split(",") for l in open(path)][1:]
    series = {"baro": [], "app": [], "ekf": []}; climb = []; steps = []
    dev = next((r[2] for r in rows if r[1] == "param" and r[3] == "DEV_OPTIONS"), "")
    rows = [r for r in rows if r[1] != "param"]
    for r in rows:
        t, kind, v = float(r[0]), r[1], float(r[2])
        if kind == "true": steps.append((t, v))
        elif kind in series:
            series[kind].append((t, v))
            if kind == "ekf" and r[3]: climb.append((t, float(r[3])))
    end = max((s[-1][0] for s in series.values() if s), default=0.0)
    lines = ["K43 ground comparison: %s" % os.path.basename(path), "duration %.0f s, steps %d" % (end, len(steps))]
    # DEV_OPTIONS as read at the start; without it, a value other than 0.00 (VFR_HUD.alt is 0.00 unless the value is 2)
    ekf_sent = (int(dev) & 2 != 0) if dev != "" else any(abs(v) > 1e-6 for _, v in series["ekf"])
    lines.append("DEV_OPTIONS %s" % (dev if dev != "" else "not read"))
    if ekf_sent:                                                  # heights from the start, like the barometer's
        base = [v for t, v in series["ekf"] if 0.5 <= t <= 2.5] or [series["ekf"][0][1]]
        e0 = sum(base) / len(base)
        series["ekf"] = [(t, v - e0) for t, v in series["ekf"]]
    for k, s in series.items():
        if len(s) > 2:
            rate = (len(s) - 1) / (s[-1][0] - s[0][0]) if s[-1][0] > s[0][0] else 0
            lines.append("  %-4s %5d samples, %.1f per s%s" % (k, len(s), rate, "" if k != "ekf" or ekf_sent else "  (DEV_OPTIONS is not 2: VFR_HUD.alt is 0.00, no estimate)"))
    lines.append("")
    lines.append("step  true m   from-to s   baro mean/sd     app mean/sd      ekf mean/sd      (last 70 % of each step)")
    bounds = steps + [(end, None)]
    for i in range(len(steps)):
        (ta, h), tb = bounds[i], bounds[i + 1][0]
        t1 = ta + 0.3 * (tb - ta)
        cell = []
        for k in ("baro", "app", "ekf"):
            v = [x for t, x in series[k] if t1 <= t < tb]
            if len(v) > 1 and (k != "ekf" or ekf_sent):
                m = sum(v) / len(v); sd = math.sqrt(sum((x - m) ** 2 for x in v) / (len(v) - 1))
                cell.append("%+6.2f / %.3f" % (m, sd))
            else:
                cell.append("      -        ")
        lines.append("%3d  %6.2f  %5.0f-%-5.0f  %s  %s  %s" % (i, h, ta, tb, *cell))
    # Error against the true height over all steps (bias removed per sensor at the first step), and drift at rest.
    lines.append("")
    for k in ("baro", "app", "ekf"):
        if k == "ekf" and not ekf_sent: continue
        errs = []
        for i in range(len(steps)):
            (ta, h), tb = bounds[i], bounds[i + 1][0]
            t1 = ta + 0.3 * (tb - ta)
            errs += [x - h for t, x in series[k] if t1 <= t < tb]
        if errs:
            rms = math.sqrt(sum(e * e for e in errs) / len(errs))
            lines.append("  %-4s error against the true height: rms %.3f m, worst %+.2f m" % (k, rms, max(errs, key=abs)))
    if climb:
        still = [c for t, c in climb]
        lines.append("  ekf climb rate: largest %+.2f / %+.2f m/s (on the floor and in the hand; B32 drifted 0.10-0.12 before lift-off)" % (min(still), max(still)))
    text = "\n".join(lines) + "\n"
    print(text, end="")
    open(os.path.splitext(path)[0] + "_report.txt", "w").write(text)


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("host", nargs="?")
    ap.add_argument("--port", type=int, default=5760)
    ap.add_argument("--seconds", type=float, default=900)
    ap.add_argument("--out", default=time.strftime("height_compare_%Y-%m-%d_%H%M%S.csv"))
    ap.add_argument("--report")
    a = ap.parse_args()
    if a.report: report(a.report)
    elif a.host: record(a)
    else: ap.error("give HOST, or --report FILE")
