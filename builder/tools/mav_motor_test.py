#!/usr/bin/env python3
"""Bench motor test over the DroneBridge TCP port. NO PROPELLERS.

  mav_motor_test.py HOST SEQ [PERCENT] [SECONDS]   SEQ 1-4 = QGroundControl buttons A-D

Sends MAV_CMD_DO_MOTOR_TEST (209); the controller stops the motor by itself after SECONDS.
Limits enforced here: at most 15 % and 4 s. Failsafe: the test times out; pulling the battery plug stops everything.
"""
import struct, sys, time
import os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..", "bridge", "tools"))
import mav_params as mp
mp.EXTRA.update({76: 152, 77: 143, 253: 83})

host, seq = sys.argv[1], int(sys.argv[2])
pct = min(float(sys.argv[3]) if len(sys.argv) > 3 else 10, 15)
secs = min(float(sys.argv[4]) if len(sys.argv) > 4 else 3, 4)
L = mp.Link(host); fc = None; t = time.time()
while time.time() - t < 8 and not fc:
    for s, c, m, p in L.recv():
        if m == 0 and c == 1: fc = (s, c)
if not fc: sys.exit("no heartbeat from the flight controller")
L.send(76, struct.pack("<7fHBBB", seq, 0, pct, secs, 0, 0, 0, 209, fc[0], fc[1], 0))
t = time.time(); ack = None; texts = []
while time.time() - t < secs + 2:
    for s, c, m, p in L.recv(0.1):
        if m == 77 and struct.unpack_from("<H", p + b"\0\0\0", 0)[0] == 209: ack = (p + b"\0\0\0")[2]
        if m == 253: texts.append(p[1:].rstrip(b"\0").decode("ascii", "replace"))
print("motor", "ABCD"[seq - 1], "%g %% for %g s:" % (pct, secs), {0: "ACCEPTED", None: "no answer"}.get(ack, "REFUSED (result %s)" % ack))
for x in texts: print("  msg:", x)
L.close()
