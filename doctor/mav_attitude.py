#!/usr/bin/env python3
"""Print roll / pitch (degrees) and battery voltage read over the DroneBridge TCP port.
  mav_attitude.py HOST [SECONDS]
Asks for ATTITUDE (30) and SYS_STATUS (1) with MAV_CMD_SET_MESSAGE_INTERVAL; changes no parameter."""
import math, struct, sys, time
import os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bridge", "tools"))
import mav_params as mp
mp.EXTRA.update({76: 152, 30: 39, 1: 124})
host = sys.argv[1]; secs = float(sys.argv[2]) if len(sys.argv) > 2 else 4
L = mp.Link(host); fc = None; t = time.time()
while time.time() - t < 8 and not fc:
    for s, c, m, p in L.recv():
        if m == 0 and c == 1: fc = (s, c)
if not fc: sys.exit("no heartbeat from the flight controller")
for mid in (30, 1):
    L.send(76, struct.pack("<7fHBBB", mid, 250000, 0, 0, 0, 0, 0, 511, fc[0], fc[1], 0))
r = []; pch = []; volt = None; t = time.time()
while time.time() - t < secs:
    for s, c, m, p in L.recv(0.1):
        if m == 30:
            q = p + bytes(28 - len(p)); r.append(math.degrees(struct.unpack_from("<f", q, 4)[0])); pch.append(math.degrees(struct.unpack_from("<f", q, 8)[0]))
        if m == 1:
            q = p + bytes(31 - len(p)); volt = struct.unpack_from("<H", q, 14)[0] / 1000
if r: print("samples %d  roll %+.1f deg  pitch %+.1f deg" % (len(r), sum(r) / len(r), sum(pch) / len(pch)))
else: print("no ATTITUDE messages")
print("battery", volt, "V")
L.close()
