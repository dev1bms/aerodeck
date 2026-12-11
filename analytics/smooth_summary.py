#!/usr/bin/env python3
"""K44: summarise smooth.csv from `q450-tool sitl --only smooth` (S1-S4 measured in SITL).

Each option was flown right and left; the drift measured just before the lean is already taken away in the
along_rel_m / v_along_rel_ms columns. Prints one line per flight and the mean of the two sides per option.
Usage: smooth_summary.py <smooth.csv> [out.txt]
"""
import csv, sys
from collections import OrderedDict

rows = list(csv.DictReader(open(sys.argv[1])))
flights = OrderedDict()
for r in rows:
    flights.setdefault(r["variant"], []).append(r)

def stats(rs):
    t = [float(r["t"]) for r in rs]
    rel = [float(r["along_rel_m"]) for r in rs]
    v = [float(r["v_along_rel_ms"]) for r in rs]
    roll = [abs(float(r["roll_deg"])) for r in rs]
    i_rel = next(i for i, r in enumerate(rs) if float(r["t"]) >= 1.0)        # the release, 1 s after the lean began
    t_rel = t[i_rel]
    after = range(i_rel, len(rs))
    far_i = max(after, key=lambda i: rel[i])
    back = rel[far_i] - min(rel[i] for i in range(far_i, len(rs)))
    stop = next((t[i] - t_rel for i in after if t[i] > t_rel + 0.3 and abs(v[i]) < 0.1), None)
    half = next((t[i] - t_rel for i in after if t[i] > t_rel and v[i] < 0.5 * max(v)), None)
    def at(sec):
        j = min(after, key=lambda i: abs(t[i] - (t_rel + sec)))
        return rel[j], v[j]
    return dict(peak=max(v), roll=max(roll), at_release=rel[i_rel], far=rel[far_i], t_far=t[far_i] - t_rel,
                back=back, at3=at(3)[0], v3=at(3)[1], at7=rel[-1], v7=v[-1], stop=stop, half=half)

out = []
fmt = "{:<28} {:>6} {:>5} {:>7} {:>8} {:>6} {:>6} {:>7} {:>6} {:>7} {:>6} {:>8} {:>7}"
out.append(fmt.format("flight", "peak", "roll", "at_rel", "farthest", "t_far", "back", "at_3s", "v_3s", "at_7s", "v_7s", "under0.1", "half_v"))
out.append(fmt.format("", "m/s", "deg", "m", "m", "s", "m", "m", "m/s", "m", "m/s", "s", "s"))
by = OrderedDict()
for name, rs in flights.items():
    s = stats(rs)
    by.setdefault(name.rsplit(" ", 1)[0], []).append(s)
    f = lambda x: "-" if x is None else "%.1f" % x
    out.append(fmt.format(name, "%.2f" % s["peak"], "%.1f" % s["roll"], "%.2f" % s["at_release"], "%.2f" % s["far"],
                          "%.1f" % s["t_far"], "%.2f" % s["back"], "%.2f" % s["at3"], "%.2f" % s["v3"], "%.2f" % s["at7"],
                          "%.2f" % s["v7"], f(s["stop"]), f(s["half"])))
out.append("")
out.append("Mean of right and left:")
for name, ss in by.items():
    m = lambda k: sum(s[k] for s in ss) / len(ss)
    stops = [s["stop"] for s in ss]
    st = "-" if None in stops else "%.1f" % (sum(stops) / len(stops))
    out.append("  %-22s peak %.2f m/s, %.2f m at the release, farthest %.2f m (%.1f s after), back %.2f m, at 3 s %.2f m and %.2f m/s, at 7 s %.2f m and %.2f m/s, under 0.1 m/s after %s s"
               % (name, m("peak"), m("at_release"), m("far"), m("t_far"), m("back"), m("at3"), m("v3"), m("at7"), m("v7"), st))
text = "\n".join(out) + "\n"
print(text, end="")
if len(sys.argv) > 2:
    open(sys.argv[2], "w").write(text)
