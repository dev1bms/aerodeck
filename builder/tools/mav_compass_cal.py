#!/usr/bin/env python3
"""Onboard compass calibration over the DroneBridge TCP port. PROPELLERS OFF: the drone is turned by hand.

  mav_compass_cal.py HOST            start, show progress while the drone is rotated, save on success
  mav_compass_cal.py HOST --test     start, listen 10 s, cancel (checks the messages only, saves nothing)

Rotate the drone slowly around every axis until 100 %. Ctrl-C or 10 minutes without a result cancels. A failed attempt stops with its reason
(fitness against COMPASS_CAL_FIT, bad orientation, bad radius); run it again after fixing the cause.
The new offsets are used after the next controller restart.
"""
import struct, sys, time
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..", "bridge", "tools"))
import mav_params as mp

mp.EXTRA.update({76: 152, 77: 143, 191: 92, 192: 36, 253: 83})
STATUS = {0: "not started", 1: "waiting", 2: "running (step 1)", 3: "running (step 2)", 4: "SUCCESS", 5: "FAILED",
          6: "FAILED: bad orientation", 7: "FAILED: bad radius"}

def cmd(l, c, *p):
    p = list(p) + [0] * (7 - len(p))
    l.send(76, struct.pack("<7fHBBB", *p, c, 1, 1, 0))

def main():
    host = sys.argv[1]; test = "--test" in sys.argv
    l = mp.Link(host); l.recv(1.0)
    cmd(l, 511, 191, 500000); cmd(l, 511, 192, 1000000)   # ask for the progress and report messages
    cmd(l, 42424, 0, 0, 1, 0, 0)          # all compasses, no silent retry (a failure must show its reason), autosave
    print("calibration started: rotate the drone slowly around every axis" if not test else "test: start sent")
    t0 = time.time(); last = -1; shown = 0; done = {}; seen = set()
    try:
        while time.time() - t0 < (10 if test else 600):
            for s, c, m, pl in l.recv(0.3):
                if s != 1: continue
                if m == 77:
                    p = pl + bytes(3)
                    k, r = struct.unpack_from("<HB", p, 0)
                    if k in (42424, 42426): print("command %d ack: %s" % (k, "accepted" if r == 0 else "result %d" % r))
                elif m == 191:
                    p = pl + bytes(27)
                    cid, st, att, pct = p[12], p[14], p[15], p[16]
                    if pct != last or time.time() - shown > 5:
                        print("compass %d: %3d %%  %s  attempt %d" % (cid + 1, pct, STATUS.get(st, st), att)); last = pct; shown = time.time()
                elif m == 253:
                    t = pl[1:51].split(b"\0")[0].decode(errors="replace")
                    if ("ag" in t or "ompass" in t) and t not in seen: seen.add(t); print("controller:", t)
                elif m == 192:
                    p = pl + bytes(54)
                    fit, ox, oy, oz = struct.unpack_from("<4f", p, 0)
                    cid, st, saved = p[40], p[42], p[43]
                    if st < 4: continue
                    if cid not in done:
                        done[cid] = st
                        print("compass %d report: %s  fitness %.1f  offsets %.0f %.0f %.0f  saved %s  orientation %d -> %d  confidence %.1f"
                              % (cid + 1, STATUS.get(st, st), fit, ox, oy, oz, bool(saved), p[48], p[49], struct.unpack_from("<f", p, 44)[0]))
            if done and not test: break
    except KeyboardInterrupt:
        print("interrupted")
    if test or not done or any(v != 4 for v in done.values()):
        ok = False
        for attempt in range(3):               # cancel on the open link and wait for the controller's answer
            try:
                cmd(l, 42426, 0)
                t1 = time.time()
                while time.time() - t1 < 3 and not ok:
                    for s, c, m, pl in l.recv(0.2):
                        if s == 1 and m == 77 and struct.unpack_from("<HB", pl + bytes(3), 0) == (42426, 0): ok = True
            except (BrokenPipeError, OSError):
                pass
            if ok: break
            try: l.close()
            except Exception: pass
            l = mp.Link(host); l.recv(3.0)
        print(("calibration cancelled on the controller" if ok else "WARNING: cancel NOT confirmed by the controller")
              + (", nothing saved" if not done else ": the attempt failed, see the report line above"))
    else:
        print("DONE: offsets saved. Restart the controller before flying.")
    l.close()

if __name__ == "__main__":
    main()
