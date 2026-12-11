#!/usr/bin/env python3
"""Level calibration: tells the controller that the way the drone stands NOW is level (ArduPilot "Calibrate Level").

  mav_level.py HOST            read only: attitude at rest and the present AHRS_TRIM values
  mav_level.py HOST --set      calibrate: the drone must stand still on a surface checked with a spirit level

Disarmed only. Writes AHRS_TRIM_X / _Y in the controller (old values are printed first: keep them to go back).
Sends MAV_CMD_PREFLIGHT_CALIBRATION with param5 = 2. Transport as in mav_params.py.
"""
import struct, sys, time, math
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..", "bridge", "tools"))
import mav_params as mp

mp.EXTRA.update({30: 39, 76: 152, 77: 143, 253: 83})


def main():
    host = sys.argv[1]; do_set = "--set" in sys.argv[2:]
    L = mp.Link(host); t = time.time(); fc = None; armed = True
    while time.time() - t < 8 and not fc:
        for s, c, m, p in L.recv():
            if m == 0 and c == 1: fc = (s, c); armed = bool((p + bytes(9))[6] & 128)
    if not fc: sys.exit("no heartbeat from the flight controller")
    if armed: sys.exit("controller is ARMED: not touching it")
    def cmd(command, *a):
        a = list(a) + [0] * (7 - len(a)); L.send(76, struct.pack("<7fHBBB", *a, command, fc[0], fc[1], 0))
    def read(n):
        for _ in range(4):
            L.send(20, struct.pack("<hBB", -1, *fc) + mp.name16(n)); t = time.time()
            while time.time() - t < 1.5:
                for s, c, m, p in L.recv(0.1):
                    if m == 22 and mp.pv(p)[0] == n: return mp.pv(p)[1]
        return None
    def attitude(sec):
        cmd(511, 30, 100000); r = []; t = time.time()
        while time.time() - t < sec:
            for s, c, m, p in L.recv(0.1):
                if m == 30:
                    q = p + bytes(28 - len(p)); r.append((math.degrees(struct.unpack_from("<f", q, 4)[0]), math.degrees(struct.unpack_from("<f", q, 8)[0])))
        if len(r) < 5: sys.exit("no attitude data")
        ro = [x[0] for x in r]; pi = [x[1] for x in r]
        return sum(ro) / len(ro), sum(pi) / len(pi), max(max(ro) - min(ro), max(pi) - min(pi))
    trims = lambda: tuple(read(n) for n in ("AHRS_TRIM_X", "AHRS_TRIM_Y"))
    tx, ty = trims(); ro, pi, spread = attitude(3)
    print("before: roll %+.2f  pitch %+.2f deg (moved %.2f deg in 3 s)   AHRS_TRIM_X %s  AHRS_TRIM_Y %s (radians)" % (ro, pi, spread, tx, ty))
    if not do_set:
        print("read only. On a level surface both angles should read within about 0.3 deg of zero."); return
    if tx is None or ty is None: sys.exit("could not read AHRS_TRIM: nothing changed")
    if spread > 0.3: sys.exit("the drone is moving: nothing changed")
    if max(abs(ro), abs(pi)) > 8: sys.exit("more than 8 deg from level: this is not a level surface, nothing changed")
    cmd(241, 0, 0, 0, 0, 2); res = None; t = time.time()
    while time.time() - t < 15 and res is None:
        for s, c, m, p in L.recv(0.2):
            if m == 77 and struct.unpack_from("<H", p + b"\0\0\0", 0)[0] == 241: res = (p + b"\0\0\0")[2]
            elif m == 253: print("  controller:", p[1:].split(b"\0")[0].decode("ascii", "replace"))
    if res != 0: sys.exit("controller answered %s (0 = accepted): check the values with a read-only run" % res)
    time.sleep(1.0); nx, ny = trims(); ro, pi, spread = attitude(3)
    print("after:  roll %+.2f  pitch %+.2f deg   AHRS_TRIM_X %s  AHRS_TRIM_Y %s" % (ro, pi, nx, ny))
    print("RESULT:", "level set" if max(abs(ro), abs(pi)) < 0.5 else "NOT level after calibration: read again")


if __name__ == "__main__":
    main()
