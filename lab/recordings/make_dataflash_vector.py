#!/usr/bin/env python3
"""A synthetic ArduCopter 4.7.3 DataFlash log for the Swift reader and `aerodeck analyze` (phase E2).

    python3 -B lab/recordings/make_dataflash_vector.py

Writes core/Tests/AeroDeckCoreTests/Vectors/dataflash/synthetic.bin and synthetic.expected.json. No real log is
published (the project shares no flight-controller logs), so Core's tests read this one: the message formats are those of ArduCopter 4.7.3 (FMT records copied
from a real log of the reference aircraft), the values are made up and chosen so every number of the analysis is known:

  boot      ArduCopter V4.7.3, a board line with a made-up unique id (must come out as <id>), quad X,
            SERVO1-4_FUNCTION 35/34/36/33 (outputs 1-4 drive M3, M2, M4, M1: D80), MOT_PWM 1000-2000, MOT_SPIN_MAX 0.95
  10.0 s    armed (MAVLink) in ALT_HOLD; 11.0 s NOT_LANDED
  12-30 s   steady hover at 0.8 m: ThO 0.30 +/- 0.05; motors M1 1549, M2 1570, M3 1498, M4 1496 us; compass field linear in
            ThO with slopes X -550, Y +860, Z -1030 mGauss per unit
  30-31 s   M2 at the output limit (1950 us) for 1.0 s, roll 10 deg, vibration 35 m/s2, 3 clipping events, ERR thrust loss
  40.0 s    disarmed (landed)
  plus      5 bytes of garbage between two records (1 resync), GPS records without a fix (zero position), and one TST
            record with every field type the reader knows, read back by analytics/df_read.py into the expected file.

The expected file holds what analytics/df_read.py reads from the .bin (message counts, resyncs, the TST row): the Swift
reader must read the same. tools/check_recordings.py regenerates both files in CI and compares them with Git.
"""
import json, math, os, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "analytics"))
import df_read  # noqa: E402

OUT = os.path.join(ROOT, "core", "Tests", "AeroDeckCoreTests", "Vectors", "dataflash")

# (type, name, format, columns): ArduCopter 4.7.3 as read from a real log, plus TST.
FORMATS = [
    (32, "PARM", "QNff", "TimeUS,Name,Value,Default"),
    (182, "EV", "QB", "TimeUS,Id"),
    (121, "MODE", "QMBB", "TimeUS,Mode,ModeNum,Rsn"),
    (94, "GPS", "QBBIHBcLLeffffB", "TimeUS,I,Status,GMS,GWk,NSats,HDop,Lat,Lng,Alt,Spd,GCrs,VZ,Yaw,U"),
    (59, "MSG", "QBBZ", "TimeUS,ID,Seq,Message"),
    (62, "RCOU", "QHHHHHHHHHHHHHH", "TimeUS,C1,C2,C3,C4,C5,C6,C7,C8,C9,C10,C11,C12,C13,C14"),
    (88, "BAT", "QBfffffcfBBB", "TimeUS,Inst,Volt,VoltR,Curr,CurrTot,EnrgTot,Temp,Res,RemPct,H,SH"),
    (111, "MAG", "QBhhhhhhhhhBI", "TimeUS,I,MagX,MagY,MagZ,OfsX,OfsY,OfsZ,MOX,MOY,MOZ,Health,S"),
    (167, "VIBE", "QBfffI", "TimeUS,IMU,VibeX,VibeY,VibeZ,Clip"),
    (72, "ATT", "QffffffB", "TimeUS,DesRoll,Roll,DesPitch,Pitch,DesYaw,Yaw,AEKF"),
    (187, "ARM", "QBIBB", "TimeUS,ArmState,ArmChecks,Forced,Method"),
    (185, "ERR", "QBB", "TimeUS,Subsys,ECode"),
    (0, "CTUN", "Qffffffffffff", "TimeUS,ThI,ABst,ThO,ThH,DAlt,Alt,BAlt,DSAlt,SAlt,TAlt,DCRt,CRt"),
    (200, "TST", "QbBhHiIfdnNZcCeELMqga", "TimeUS,b,B,h,H,i,I,f,d,n,N,Z,c,C,e,E,L,M,q,g,a"),
]
TYPES = {"a": "32h", "b": "b", "B": "B", "h": "h", "H": "H", "i": "i", "I": "I", "f": "f", "d": "d", "n": "4s", "N": "16s",
         "Z": "64s", "c": "h", "C": "H", "e": "i", "E": "I", "L": "i", "M": "B", "q": "q", "Q": "Q", "g": "e"}
BY_NAME = {name: (t, fmt) for t, name, fmt, _ in FORMATS}


def record(name, *values):
    t, fmt = BY_NAME[name]
    flat = []
    for c, v in zip(fmt, values):
        if c == "a": flat.extend(v)
        elif c in "nNZ": flat.append(v.encode("ascii"))
        else: flat.append(v)
    return b"\xa3\x95" + bytes([t]) + struct.pack("<" + "".join(TYPES[c] for c in fmt), *flat)


def fmt_record(t, name, fmt, cols):
    length = 3 + struct.calcsize("<" + "".join(TYPES[c] for c in fmt))
    return b"\xa3\x95\x80" + struct.pack("<BB4s16s64s", t, length, name.encode(), fmt.encode(), cols.encode())


def us(seconds):
    return int(round(seconds * 1e6))


def build():
    out = [fmt_record(*f) for f in FORMATS]
    boot = 0.5
    for i, text in enumerate(["ArduCopter V4.7.3 (d9c5097c)", "ChibiOS: d103983f", "MatekF405-TE 0123ABCD 4567EF01 89ABCDEF", "Frame: QUAD/X"]):
        out.append(record("MSG", us(boot), 20 + i, 0, text))
    params = [("FRAME_CLASS", 1), ("FRAME_TYPE", 1), ("MOT_PWM_MIN", 1000), ("MOT_PWM_MAX", 2000), ("MOT_SPIN_MAX", 0.95),
              ("MOT_THST_HOVER", 0.3), ("SERVO1_FUNCTION", 35), ("SERVO2_FUNCTION", 34), ("SERVO3_FUNCTION", 36), ("SERVO4_FUNCTION", 33),
              ("BATT_LOW_VOLT", 10.5), ("BATT_CRT_VOLT", 10.0), ("FS_THR_ENABLE", 3), ("DEV_OPTIONS", 0)]
    for name, value in params:
        out.append(record("PARM", us(0.6), name, float(value), float(value)))
    out.append(record("TST", us(0.7), -5, 250, -1234, 54321, -123456789, 4000000000, 1.25, -2.5e-3, "abcd", "sixteen chars ok", "a zero-padded text",
                      -1234, 54321, -123456789, 4000000000, 123456789, 7, -1234567890123, 1.5, [k * -3 for k in range(32)]))
    out.append(record("MODE", us(1.0), 0, 0, 26))
    out.append(record("MODE", us(9.0), 2, 2, 2))
    events = {10.0: [record("ARM", us(10.0), 1, 0, 0, 1)], 11.0: [record("EV", us(11.0), 28)],
              30.6: [record("ERR", us(30.6), 25, 1)], 30.7: [record("MSG", us(30.7), 40, 0, "Potential Thrust Loss (2)")],
              32.0: [record("ERR", us(32.0), 25, 0)], 40.0: [record("ARM", us(40.0), 0, 0, 0, 13)]}
    clip = 0
    for k in range(10, 451):                      # 1.0 to 45.0 s at 10 Hz
        t = k / 10
        for when in sorted(events):
            if abs(when - t) < 1e-9: out.extend(events.pop(when))
        armed = 10.0 <= t < 40.0
        roll = pitch = 0.0
        vz = 2.0
        m = [1000, 1000, 1000, 1000]              # motors M1-M4
        if not armed:
            tho, alt = 0.0, 0.0
        elif t < 12.0:
            tho, alt = 0.1 + 0.1 * (t - 10.0), 0.4 * (t - 10.0)
            m = [1300] * 4
        elif t < 38.0:
            tho, alt = 0.30 + 0.05 * math.sin(2 * math.pi * (t - 12.0) / 5), 0.8
            roll, pitch = math.sin(t), math.cos(t)
            vz = 5.0
            m = [1549, 1570, 1498, 1496]
            if 30.0 <= t < 31.0:
                m = [1549, 1950, 1498, 1496]
                roll, vz = 10.0, 35.0
                if abs(t - 30.5) < 1e-9: clip = 3
        else:
            tho, alt = 0.2, 0.25 * (40.0 - t) / 2       # under the 0.3 m of the steady-hover test
            m = [1400] * 4
        outputs = [m[2], m[1], m[3], m[0]]        # SERVO1-4_FUNCTION 35/34/36/33: output n drives M3, M2, M4, M1
        volts = 12.4 - (0.8 * (t - 10.0) / 30.0 if armed else (0.8 if t >= 40.0 else 0.0))
        out.append(record("ATT", us(t), 0.0, roll, 0.0, pitch, 90.0, 90.0, 0))
        out.append(record("CTUN", us(t), 0.0, 0.0, tho, 0.3, alt, alt, alt, 0.0, 0.0, 0.0, 0.0, 0.0))
        out.append(record("RCOU", us(t), *outputs, *([0] * 10)))
        out.append(record("VIBE", us(t), 0, 1.0, 1.5, vz, clip))
        out.append(record("BAT", us(t), 0, volts, volts, 10.0 if armed else 0.5, 0.0, 0.0, 2500, 0.01, 80, 1, 0))
        field = [round(100 - 550 * tho), round(200 + 860 * tho), round(-400 - 1030 * tho)]
        out.append(record("MAG", us(t), 0, *field, 0, 0, 0, 0, 0, 0, 1, 0))
        if k % 10 == 0:
            out.append(record("GPS", us(t), 0, 1, 0, 0, 0, 9999, 0, 0, 0, 0.0, 0.0, 0.0, 0.0, 0))
        if k == 200:
            out.append(b"\x00\x01\x02\x03\x04")   # garbage: one resync
    return b"".join(out)


def main():
    os.makedirs(OUT, exist_ok=True)
    data = build()
    path = os.path.join(OUT, "synthetic.bin")
    with open(path, "wb") as f: f.write(data)
    log = df_read.read(path)
    meta = log.pop("_meta")["rows"][0]
    tst = log["TST"]["rows"][0]
    expected = {
        "made_by": "lab/recordings/make_dataflash_vector.py, read back with analytics/df_read.py",
        "bytes": meta[0], "resyncs": meta[1],
        "counts": {name: len(table["rows"]) for name, table in sorted(log.items())},
        "tst": {"columns": log["TST"]["cols"], "row": [list(v) if isinstance(v, tuple) else v for v in tst]},
    }
    with open(os.path.join(OUT, "synthetic.expected.json"), "w") as f:
        json.dump(expected, f, indent=1, sort_keys=True)
        f.write("\n")
    print("wrote %s (%d bytes, %d messages, %d resync)" % (os.path.relpath(path, ROOT), len(data), sum(expected["counts"].values()), meta[1]))


if __name__ == "__main__":
    main()
