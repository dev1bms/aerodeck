#!/usr/bin/env python3
"""Listen for MAVLink on a serial port and ask the autopilot for its firmware version.

    mav_probe.py PORT [BAUD ...]        # default bauds: 57600 115200

Reads HEARTBEAT (and STATUSTEXT) frames, sends one GCS heartbeat and a request for
AUTOPILOT_VERSION, prints what came back. No parameter is changed.
"""
import struct
import sys
import time

import serial

CRC_EXTRA = {0: 50, 76: 152, 148: 178, 253: 83}


def x25(data, crc=0xFFFF):
    for b in data:
        t = b ^ (crc & 0xFF)
        t = (t ^ (t << 4)) & 0xFF
        crc = ((crc >> 8) ^ (t << 8) ^ (t << 3) ^ (t >> 4)) & 0xFFFF
    return crc


def frame_v2(seq, sysid, compid, msgid, payload):
    body = bytes([len(payload), 0, 0, seq, sysid, compid]) + msgid.to_bytes(3, "little") + payload
    crc = x25(body + bytes([CRC_EXTRA[msgid]]))
    return b"\xfd" + body + struct.pack("<H", crc)


def parse(buf):
    """Yields (version, sysid, compid, msgid, payload) for frames with a known, valid CRC."""
    i = 0
    while i < len(buf):
        c = buf[i]
        if c == 0xFD and i + 12 <= len(buf):
            n, incompat = buf[i + 1], buf[i + 2]
            end = i + 10 + n + 2 + (13 if incompat & 1 else 0)
            if end <= len(buf):
                msgid = int.from_bytes(buf[i + 7:i + 10], "little")
                crc = struct.unpack("<H", buf[i + 10 + n:i + 12 + n])[0]
                if msgid in CRC_EXTRA and x25(buf[i + 1:i + 10 + n] + bytes([CRC_EXTRA[msgid]])) == crc:
                    yield 2, buf[i + 5], buf[i + 6], msgid, buf[i + 10:i + 10 + n]
                    i = end
                    continue
        elif c == 0xFE and i + 8 <= len(buf):
            n = buf[i + 1]
            end = i + 6 + n + 2
            if end <= len(buf):
                msgid = buf[i + 5]
                crc = struct.unpack("<H", buf[i + 6 + n:i + 8 + n])[0]
                if msgid in CRC_EXTRA and x25(buf[i + 1:i + 6 + n] + bytes([CRC_EXTRA[msgid]])) == crc:
                    yield 1, buf[i + 3], buf[i + 4], msgid, buf[i + 6:i + 6 + n]
                    i = end
                    continue
        i += 1


def listen(port, baud, seconds=6.0):
    s = serial.Serial(port, baud, timeout=0.2)
    buf = b""
    t0 = time.time()
    asked = False
    seen = {"bytes": 0, "heartbeat": None, "version": None, "text": []}
    while time.time() - t0 < seconds:
        d = s.read(512)
        buf += d
        seen["bytes"] += len(d)
        for ver, sysid, compid, msgid, p in parse(buf):
            if msgid == 0:
                p = p + b"\x00" * (9 - len(p))
                custom_mode, mtype, autopilot, base_mode, status, mver = struct.unpack("<IBBBBB", p[:9])
                seen["heartbeat"] = dict(mavlink=ver, sysid=sysid, compid=compid, type=mtype, autopilot=autopilot,
                                         base_mode=base_mode, system_status=status)
            elif msgid == 148:
                p = p + b"\x00" * (60 - len(p))
                v = struct.unpack("<I", p[16:20])[0]
                seen["version"] = "%d.%d.%d (type %d), git %s" % (v >> 24, (v >> 16) & 255, (v >> 8) & 255, v & 255,
                                                                  p[36:44].rstrip(b"\x00").decode("ascii", "replace"))
            elif msgid == 253:
                seen["text"].append(p[1:].rstrip(b"\x00").decode("ascii", "replace"))
        buf = buf[-600:]
        if seen["heartbeat"] and not asked:
            hb = seen["heartbeat"]
            s.write(frame_v2(0, 255, 190, 0, struct.pack("<IBBBBB", 0, 6, 8, 0, 4, 3)))
            cmd = struct.pack("<7fHBBB", 148, 0, 0, 0, 0, 0, 0, 512, hb["sysid"], hb["compid"], 0)
            s.write(frame_v2(1, 255, 190, 76, cmd))
            asked = True
        if seen["version"]:
            break
    s.close()
    return seen


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    bauds = [int(b) for b in sys.argv[2:]] or [57600, 115200]
    for baud in bauds:
        r = listen(sys.argv[1], baud)
        print(baud, r)
        if r["heartbeat"]:
            break
