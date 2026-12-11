#!/usr/bin/env python3
"""Byte vectors for the Swift MAVLink core, produced by the Python tools that already fly the Q450-P1.

  python3 -B tools/make_vectors.py            writes AeroDeckCore/Tests/AeroDeckCoreTests/Vectors/vectors.json

Nothing here opens a socket: `mav_params.Link` is built without its `nc` process and given fake pipes.

- "x25":    checksums from `mav_params.x25`.
- "encode": frames written by `mav_params.Link.send` itself (station 255/190, as `fly_keys.py` sends them),
            plus the same messages under the app's own station id, framed by `frame()` below. `frame()` is
            checked against `Link.send` byte for byte before it is used.
- "decode": frames as the flight controller sends them (system 1, component 1). Every frame is first read
            back by `mav_params.Link.recv`, and the expected values under "reference" are the attributes
            that `fly_keys.Drone.poll` sets from it. Values under "layout" come from the field layout of
            the MAVLink message definition and are not read by the Python tools.
"""
import json, math, os, struct, sys, types

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))  # repository root
sys.path.insert(0, os.path.join(ROOT, "bridge", "tools"))
sys.path.insert(0, os.path.join(ROOT, "lab", "reference-pilot"))
import mav_params as mp      # noqa: E402
import fly_keys as fk        # noqa: E402  (adds its CRC_EXTRA numbers to mp.EXTRA; main() is not run)

OUT = os.path.join(ROOT, "core", "Tests", "AeroDeckCoreTests", "Vectors", "vectors.json")


class Sink:
    def __init__(self): self.data = b""
    def write(self, d): self.data += d


class Source:
    def __init__(self, data=b""): self.data = data
    def read(self, n):
        d, self.data = self.data, b""
        return d or None


def offline_link(incoming=b"", seq=0):
    """A real mav_params.Link without the `nc` process."""
    link = mp.Link.__new__(mp.Link)
    link.p = types.SimpleNamespace(stdin=Sink(), stdout=Source(incoming))
    link.buf = b""; link.seq = seq
    return link


def frame(msgid, payload, seq, sysid, compid):
    body = struct.pack("<BBBBBBBBB", len(payload), 0, 0, seq, sysid, compid, msgid & 255, (msgid >> 8) & 255, msgid >> 16) + payload
    return b"\xfd" + body + struct.pack("<H", mp.x25(body + bytes([mp.EXTRA[msgid]])))


def trimmed(payload):
    """MAVLink 2 payload truncation as the flight controller does it: trailing zero bytes cut, one byte kept."""
    p = payload.rstrip(b"\0")
    return p if p else payload[:1]


HEARTBEAT_GCS = struct.pack("<IBBBBB", 0, 6, 8, 0, 4, 3)          # exactly what fly_keys.Drone.override sends


def command_long(command, params, target=(1, 1)):
    a = list(params) + [0] * (7 - len(params))
    return struct.pack("<7fHBBB", *a, command, target[0], target[1], 0)   # as fly_keys.Drone.cmd


# The message rates fly_keys.Drone.connect asks for, minus RC_CHANNELS (65), which the cockpit does not show.
RATES = [(30, 50000), (1, 500000), (33, 100000), (74, 100000), (241, 50000)]


def encode_vectors():
    out = []
    link = offline_link()
    sent = [("heartbeat", 0, HEARTBEAT_GCS, {})]
    for mid, us in RATES:
        sent.append(("interval", 76, command_long(511, (mid, us)), {"message": mid, "interval_us": us, "target": [1, 1]}))
    for kind, msgid, payload, extra in sent:
        seq = link.seq; before = len(link.p.stdin.data)
        link.send(msgid, payload)
        wire = link.p.stdin.data[before:]
        assert wire == frame(msgid, payload, seq, 255, 190), "frame() differs from mav_params.Link.send"
        out.append(dict(kind=kind, source="mav_params.Link.send", seq=seq, sysid=255, compid=190, frame=wire.hex(), **extra))
    # Sequence wrap, written by Link.send as well.
    link = offline_link(seq=255)
    link.send(0, HEARTBEAT_GCS); link.send(0, HEARTBEAT_GCS)
    data = link.p.stdin.data
    out.append(dict(kind="heartbeat", source="mav_params.Link.send", seq=255, sysid=255, compid=190, frame=data[:21].hex()))
    out.append(dict(kind="heartbeat", source="mav_params.Link.send", seq=0, sysid=255, compid=190, frame=data[21:].hex()))
    # The app's own station id (it watches; it is not the ground station that the failsafe listens to).
    seq = 7
    for kind, msgid, payload, extra in sent:
        out.append(dict(kind=kind, source="frame() checked against Link.send", seq=seq, sysid=254, compid=190,
                        frame=frame(msgid, payload, seq, 254, 190).hex(), **extra))
        seq += 1
    return out


def text50(s):
    return s.encode("ascii").ljust(50, b"\0")[:50]


def incoming_messages():
    """(name, msgid, full payload, layout values) for the eight messages of the cockpit."""
    r = math.radians
    m = []
    m.append(("heartbeat_disarmed_stabilize", 0, struct.pack("<IBBBBB", 0, 2, 3, 81, 3, 3),
              dict(custom_mode=0, type=2, autopilot=3, base_mode=81, system_status=3, mavlink_version=3)))
    m.append(("heartbeat_armed_althold", 0, struct.pack("<IBBBBB", 2, 2, 3, 81 | 128, 4, 3),
              dict(custom_mode=2, type=2, autopilot=3, base_mode=209, system_status=4, mavlink_version=3)))
    m.append(("heartbeat_land", 0, struct.pack("<IBBBBB", 9, 2, 3, 89 | 128, 4, 3),
              dict(custom_mode=9, type=2, autopilot=3, base_mode=217, system_status=4, mavlink_version=3)))
    health_ok = 0x1000_0000 | 0x0020_002F
    m.append(("sys_status_prearm_ok", 1, struct.pack("<IIIHHhHHHHHHb", 0x1320_FC2F, 0x1120_FC2F, health_ok, 148, 12314, -1, 0, 0, 0, 0, 0, 0, -1),
              dict(present=0x1320_FC2F, enabled=0x1120_FC2F, health=health_ok, load=148, voltage_mv=12314, current_ca=-1, battery_remaining=-1)))
    m.append(("sys_status_prearm_fail_low", 1, struct.pack("<IIIHHhHHHHHHb", 0x1320_FC2F, 0x1120_FC2F, 0x0020_002F, 201, 10480, 1250, 0, 0, 0, 0, 0, 0, 37),
              dict(present=0x1320_FC2F, enabled=0x1120_FC2F, health=0x0020_002F, load=201, voltage_mv=10480, current_ca=1250, battery_remaining=37)))
    m.append(("sys_status_with_extensions", 1, struct.pack("<IIIHHhHHHHHHbIII", 0x1320_FC2F, 0x1120_FC2F, health_ok, 150, 11872, -1, 0, 0, 0, 0, 0, 0, -1, 1, 1, 1),
              dict(present=0x1320_FC2F, enabled=0x1120_FC2F, health=health_ok, load=150, voltage_mv=11872, current_ca=-1, battery_remaining=-1)))
    m.append(("attitude_tilted", 30, struct.pack("<I6f", 734512, r(36.0), r(-34.0), r(171.5), 0.01, -0.02, 0.003),
              dict(time_boot_ms=734512, roll=r(36.0), pitch=r(-34.0), yaw=r(171.5))))
    m.append(("attitude_level", 30, struct.pack("<I6f", 21500, r(0.1), 0.0, r(-12.0), 0.0, 0.0, 0.0),
              dict(time_boot_ms=21500, roll=r(0.1), pitch=0.0, yaw=r(-12.0))))
    m.append(("attitude_all_zero_after_time", 30, struct.pack("<I6f", 5000, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0),
              dict(time_boot_ms=5000, roll=0.0, pitch=0.0, yaw=0.0)))
    m.append(("global_position_hover", 33, struct.pack("<IiiiihhhH", 800120, 0, 0, 3210, 612, 0, 0, 0, 17150),
              dict(time_boot_ms=800120, lat=0, lon=0, alt_mm=3210, relative_alt_mm=612, vx=0, vy=0, vz=0, hdg=17150)))
    m.append(("global_position_below_start", 33, struct.pack("<IiiiihhhH", 800320, 411234567, 21234567, 95310, -184, 12, -7, 31, 65535),
              dict(time_boot_ms=800320, lat=411234567, lon=21234567, alt_mm=95310, relative_alt_mm=-184, vx=12, vy=-7, vz=31, hdg=65535)))
    m.append(("vfr_hud_climbing", 74, struct.pack("<4fhH", 0.0, 0.12, 0.0, 0.43, 171, 26),
              dict(airspeed=0.0, groundspeed=0.12, alt=0.0, climb=0.43, heading=171, throttle=26)))
    m.append(("vfr_hud_sinking", 74, struct.pack("<4fhH", 0.0, 0.0, 0.0, -0.61, 3, 0),
              dict(airspeed=0.0, groundspeed=0.0, alt=0.0, climb=-0.61, heading=3, throttle=0)))
    m.append(("command_ack_interval_accepted", 77, struct.pack("<HB", 511, 0), dict(command=511, result=0)))
    m.append(("command_ack_interval_failed_ext", 77, struct.pack("<HBBiBB", 511, 4, 0, 0, 254, 190), dict(command=511, result=4)))
    m.append(("vibration_calm", 241, struct.pack("<Q3f3I", 734512000, 0.42, 0.57, 0.91, 0, 0, 0),
              dict(time_usec=734512000, x=0.42, y=0.57, z=0.91, clipping=[0, 0, 0])))
    m.append(("vibration_rough_clipping", 241, struct.pack("<Q3f3I", 812000000, 18.5, 22.25, 61.75, 3, 0, 12),
              dict(time_usec=812000000, x=18.5, y=22.25, z=61.75, clipping=[3, 0, 12])))
    m.append(("statustext_prearm", 253, struct.pack("<B50s", 2, text50("PreArm: Battery 1 below minimum arming voltage")),
              dict(severity=2, text="PreArm: Battery 1 below minimum arming voltage", id=0, chunk_seq=0)))
    m.append(("statustext_info", 253, struct.pack("<B50s", 6, text50("ArduCopter V4.7.3 (d9c5097c)")),
              dict(severity=6, text="ArduCopter V4.7.3 (d9c5097c)", id=0, chunk_seq=0)))
    m.append(("statustext_full_50", 253, struct.pack("<B50s", 4, text50("X" * 50)),
              dict(severity=4, text="X" * 50, id=0, chunk_seq=0)))
    long_text = "PreArm: Check the compass orientation, the calibration and the field before arming"
    m.append(("statustext_chunk_0", 253, struct.pack("<B50sHB", 2, text50(long_text[:50]), 77, 0),
              dict(severity=2, text=long_text[:50], id=77, chunk_seq=0)))
    m.append(("statustext_chunk_1", 253, struct.pack("<B50sHB", 2, text50(long_text[50:]), 77, 1),
              dict(severity=2, text=long_text[50:], id=77, chunk_seq=1)))
    return m


def reference_decode(wire):
    """What fly_keys.Drone.poll makes of one frame (None for values it does not set)."""
    link = offline_link(wire)
    saved, fk.Drone.new_link = fk.Drone.new_link, (lambda self: link)
    try: d = fk.Drone("offline", "tcp")       # tcp: no keepalive heartbeat is sent from poll()
    finally: fk.Drone.new_link = saved
    try: d.poll()
    except ValueError as e:      # fly_keys pads with bytes(31 - len(p)): a SYS_STATUS that carries its extension fields is longer
        return {"error": "fly_keys.Drone.poll raises ValueError: %s" % e}
    ref = {"fc": list(d.fc) if d.fc else None, "mode": d.mode, "armed": d.armed if d.fc else None,
           "roll_deg": d.roll, "pitch_deg": d.pitch, "volt": d.volt, "health": d.health, "alt": d.alt,
           "climb": d.climb, "throttle_out": d.out, "vib_max": d.vib, "clip_sum": d.clip,
           "texts": d.texts, "acks": [list(a) for a in d.acks]}
    return ref


def decode_vectors():
    out = []; seq = 40
    for name, msgid, payload, layout in incoming_messages():
        for variant, body in (("full", payload), ("trimmed", trimmed(payload))):
            if variant == "trimmed" and body == payload: continue
            wire = frame(msgid, body, seq, 1, 1)
            got = offline_link(wire).recv(0)
            assert got == [(1, 1, msgid, body)], "mav_params.Link.recv does not read this frame back: " + name
            out.append(dict(name=name + "_" + variant, msgid=msgid, seq=seq, sysid=1, compid=1, frame=wire.hex(),
                            payload=body.hex(), layout=layout, reference=reference_decode(wire)))
            seq = (seq + 1) & 255
    return out


def stream_vectors(decode):
    """Frames glued together with noise, a broken checksum and a message the app does not know (RC_CHANNELS)."""
    good = [bytes.fromhex(v["frame"]) for v in decode[:6]]
    broken = bytearray(good[2]); broken[-1] ^= 0x5A
    rc = frame(65, struct.pack("<I18HBB", 900000, *([1500] * 18), 18, 255), 99, 1, 1)   # in the Python table, not in the app's
    parts = [b"\x00\x13", good[0], good[1], bytes(broken), good[3], rc, good[4], b"\xfe\x01\x02", good[5]]
    stream = b"".join(parts)
    ref = offline_link(stream).recv(0)
    want = [(1, 1, 0, good[0][10:-2]), (1, 1, 0, good[1][10:-2]), (1, 1, 1, good[3][10:-2]), (1, 1, 65, rc[10:-2]),
            (1, 1, 1, good[4][10:-2]), (1, 1, 1, good[5][10:-2])]
    assert ref == want, "mav_params.Link.recv reads the noisy stream differently: %r" % (ref,)
    # A lone start byte in front of a frame: mav_params.Link.recv waits for 253 more bytes there and returns
    # nothing more (checked below); the Swift parser must still find every frame.
    stray = b"".join([good[0], b"\xfd", good[1], good[3], b"\xfd\xfd", good[4], good[5]])
    assert len(offline_link(stray).recv(0)) == 1
    frames = lambda fs: [dict(sysid=s, compid=c, msgid=m, payload=p.hex()) for s, c, m, p in fs]
    return dict(noisy=dict(stream=stream.hex(), frames=frames(want), checksum_failures=1,
                           note="frames = what mav_params.Link.recv returns for this stream (it knows message 65)"),
                stray_start_bytes=dict(stream=stray.hex(), frames=frames([want[0], want[1], want[2], want[4], want[5]]),
                                       note="mav_params.Link.recv returns only the first frame here; expected = every whole frame"))


# ---- The wider instrument set and the read-only questions (stage A2) ---------------------------------------
# Field lists as in the official common.xml / ardupilotmega.xml (base fields only, in declaration order). The wire
# order and CRC_EXTRA are derived here with the MAVLink generator's rules, independently of the Swift code.
SIZES = {"uint64_t": 8, "int64_t": 8, "double": 8, "uint32_t": 4, "int32_t": 4, "float": 4, "uint16_t": 2, "int16_t": 2,
         "uint8_t": 1, "int8_t": 1, "char": 1}
PACK = {"uint64_t": "Q", "int64_t": "q", "double": "d", "uint32_t": "I", "int32_t": "i", "float": "f", "uint16_t": "H",
        "int16_t": "h", "uint8_t": "B", "int8_t": "b"}
DEFS = {
    2: ("SYSTEM_TIME", "uint64_t time_unix_usec; uint32_t time_boot_ms"),
    20: ("PARAM_REQUEST_READ", "uint8_t target_system; uint8_t target_component; char param_id[16]; int16_t param_index"),
    21: ("PARAM_REQUEST_LIST", "uint8_t target_system; uint8_t target_component"),
    22: ("PARAM_VALUE", "char param_id[16]; float param_value; uint8_t param_type; uint16_t param_count; uint16_t param_index"),
    24: ("GPS_RAW_INT", "uint64_t time_usec; uint8_t fix_type; int32_t lat; int32_t lon; int32_t alt; uint16_t eph; uint16_t epv; "
                        "uint16_t vel; uint16_t cog; uint8_t satellites_visible"),
    27: ("RAW_IMU", "uint64_t time_usec; int16_t xacc; int16_t yacc; int16_t zacc; int16_t xgyro; int16_t ygyro; int16_t zgyro; "
                    "int16_t xmag; int16_t ymag; int16_t zmag"),
    29: ("SCALED_PRESSURE", "uint32_t time_boot_ms; float press_abs; float press_diff; int16_t temperature"),
    36: ("SERVO_OUTPUT_RAW", "uint32_t time_usec; uint8_t port; uint16_t servo1_raw; uint16_t servo2_raw; uint16_t servo3_raw; "
                             "uint16_t servo4_raw; uint16_t servo5_raw; uint16_t servo6_raw; uint16_t servo7_raw; uint16_t servo8_raw"),
    65: ("RC_CHANNELS", "uint32_t time_boot_ms; uint8_t chancount; " + "; ".join("uint16_t chan%d_raw" % i for i in range(1, 19)) + "; uint8_t rssi"),
    76: ("COMMAND_LONG", "uint8_t target_system; uint8_t target_component; uint16_t command; uint8_t confirmation; float param1; "
                         "float param2; float param3; float param4; float param5; float param6; float param7"),
    109: ("RADIO_STATUS", "uint8_t rssi; uint8_t remrssi; uint8_t txbuf; uint8_t noise; uint8_t remnoise; uint16_t rxerrors; uint16_t fixed"),
    111: ("TIMESYNC", "int64_t tc1; int64_t ts1"),
    117: ("LOG_REQUEST_LIST", "uint8_t target_system; uint8_t target_component; uint16_t start; uint16_t end"),
    118: ("LOG_ENTRY", "uint16_t id; uint16_t num_logs; uint16_t last_log_num; uint32_t time_utc; uint32_t size"),
    119: ("LOG_REQUEST_DATA", "uint8_t target_system; uint8_t target_component; uint16_t id; uint32_t ofs; uint32_t count"),
    120: ("LOG_DATA", "uint16_t id; uint32_t ofs; uint8_t count; uint8_t data[90]"),
    121: ("LOG_ERASE", "uint8_t target_system; uint8_t target_component"),
    122: ("LOG_REQUEST_END", "uint8_t target_system; uint8_t target_component"),
    125: ("POWER_STATUS", "uint16_t Vcc; uint16_t Vservo; uint16_t flags"),
    147: ("BATTERY_STATUS", "uint8_t id; uint8_t battery_function; uint8_t type; int16_t temperature; uint16_t voltages[10]; "
                           "int16_t current_battery; int32_t current_consumed; int32_t energy_consumed; int8_t battery_remaining"),
    148: ("AUTOPILOT_VERSION", "uint64_t capabilities; uint32_t flight_sw_version; uint32_t middleware_sw_version; uint32_t os_sw_version; "
                              "uint32_t board_version; uint8_t flight_custom_version[8]; uint8_t middleware_custom_version[8]; "
                              "uint8_t os_custom_version[8]; uint16_t vendor_id; uint16_t product_id; uint64_t uid"),
    152: ("MEMINFO", "uint16_t brkval; uint16_t freemem"),
    165: ("HWSTATUS", "uint16_t Vcc; uint8_t I2Cerr"),
    193: ("EKF_STATUS_REPORT", "uint16_t flags; float velocity_variance; float pos_horiz_variance; float pos_vert_variance; "
                              "float compass_variance; float terrain_alt_variance"),
    11030: ("ESC_TELEMETRY_1_TO_4", "uint8_t temperature[4]; uint16_t voltage[4]; uint16_t current[4]; uint16_t totalcurrent[4]; "
                                    "uint16_t rpm[4]; uint16_t count[4]"),
    11039: ("MCU_STATUS", "uint8_t id; int16_t MCU_temperature; uint16_t MCU_voltage; uint16_t MCU_voltage_min; uint16_t MCU_voltage_max"),
}
# Extension fields (after the base fields on the wire, not in CRC_EXTRA) that the app reads.
EXTENSIONS = {152: "uint32_t freemem32"}


def fields(msgid):
    out = []
    for part in DEFS[msgid][1].split("; "):
        t, n = part.split(" ")
        length = int(n[n.index("[") + 1:-1]) if "[" in n else 0
        out.append((t, n.split("[")[0], length))
    return out


def wire_order(msgid):
    return sorted(fields(msgid), key=lambda f: -SIZES[f[0]])     # stable: equal sizes keep their order


def crc_extra(msgid):
    data = (DEFS[msgid][0] + " ").encode()
    for t, n, length in wire_order(msgid):
        data += ("%s %s " % (t, n)).encode()
        if length: data += bytes([length])
    c = mp.x25(data)
    return (c & 0xFF) ^ (c >> 8)


def pack(msgid, values):
    """Payload in wire order, extensions after; `values` by field name (arrays as lists, char arrays as str)."""
    out = b""
    for t, n, length in wire_order(msgid):
        v = values.get(n, [0] * length if length else 0)
        if t == "char": out += v.encode().ljust(length, b"\0")
        elif length: out += struct.pack("<%d%s" % (length, PACK[t]), *v)
        else: out += struct.pack("<" + PACK[t], v)
    for part in EXTENSIONS.get(msgid, "").split("; "):
        if part:
            t, n = part.split(" ")
            if n in values: out += struct.pack("<" + PACK[t], values[n])
    return out


INSTRUMENTS = [
    ("system_time", 2, dict(time_unix_usec=1796900000123456, time_boot_ms=812345)),
    ("param_value_hover", 22, dict(param_id="MOT_THST_HOVER", param_value=0.2575, param_type=9, param_count=1215, param_index=802)),
    ("param_value_16_chars", 22, dict(param_id="SERVO13_FUNCTION", param_value=-1.0, param_type=9, param_count=1215, param_index=1100)),
    ("gps_no_fix", 24, dict(time_usec=812000000, fix_type=1, lat=0, lon=0, alt=0, eph=9999, epv=65535, vel=0, cog=65535, satellites_visible=4)),
    ("gps_3d_fix", 24, dict(time_usec=812000000, fix_type=3, lat=411234567, lon=-21234567, alt=95310, eph=121, epv=180, vel=37, cog=27150, satellites_visible=11)),
    ("raw_imu", 27, dict(time_usec=812000001, xacc=-12, yacc=7, zacc=-1001, xgyro=3, ygyro=-2, zgyro=1, xmag=182, ymag=-44, zmag=391)),
    ("scaled_pressure", 29, dict(time_boot_ms=812345, press_abs=1012.75, press_diff=0.0, temperature=3412)),
    ("servo_outputs_armed", 36, dict(time_usec=812345678, port=0, servo1_raw=1336, servo2_raw=1301, servo3_raw=1352, servo4_raw=1290)),
    ("rc_channels", 65, dict(time_boot_ms=812345, chancount=16, **{"chan%d_raw" % i: 1500 - (i == 3) * 500 for i in range(1, 17)}, rssi=255)),
    ("radio_status_bridge", 109, dict(rssi=255, remrssi=215, txbuf=0, noise=255, remnoise=255, rxerrors=0, fixed=0)),
    ("log_entry_dated", 118, dict(id=7, num_logs=7, last_log_num=7, time_utc=1796899000, size=1048576)),
    ("log_entry_undated", 118, dict(id=2, num_logs=7, last_log_num=7, time_utc=0, size=48211)),
    ("log_data_full", 120, dict(id=7, ofs=5760, count=90, data=[(i * 37 + 5) & 255 for i in range(90)])),
    ("log_data_last", 120, dict(id=7, ofs=48150, count=61, data=[(i * 11 + 1) & 255 for i in range(61)] + [0] * 29)),
    ("power_status", 125, dict(Vcc=5034, Vservo=0, flags=3)),
    ("battery_status", 147, dict(id=0, battery_function=0, type=0, temperature=32767, voltages=[11620] + [65535] * 9,
                                 current_battery=-1, current_consumed=-1, energy_consumed=-1, battery_remaining=-1)),
    ("autopilot_version", 148, dict(capabilities=0xF1EF, flight_sw_version=0x040703FF, middleware_sw_version=0, os_sw_version=0,
                                    board_version=1054 << 16, flight_custom_version=list(b"d9c5097c"), middleware_custom_version=[0] * 8,
                                    os_custom_version=list(b"88b84600"), vendor_id=0x1209, product_id=0x5741, uid=0x0031003A05513331)),
    ("meminfo_32bit", 152, dict(brkval=0, freemem=65535, freemem32=171234)),
    ("meminfo_16bit", 152, dict(brkval=0, freemem=48400)),
    ("hwstatus", 165, dict(Vcc=3291, I2Cerr=2)),
    ("ekf_status", 193, dict(flags=0x00A7, velocity_variance=0.0625, pos_horiz_variance=0.125, pos_vert_variance=0.03125,
                             compass_variance=0.5, terrain_alt_variance=0.0)),
    ("esc_telemetry", 11030, dict(temperature=[31, 32, 33, 34], voltage=[1162, 1161, 1160, 1159], current=[310, 295, 305, 300],
                                  totalcurrent=[12, 11, 12, 13], rpm=[8120, 7990, 8230, 8050], count=[1, 2, 3, 4])),
    ("mcu_status", 11039, dict(id=0, MCU_temperature=4215, MCU_voltage=3291, MCU_voltage_min=3270, MCU_voltage_max=3305)),
]

# The app's questions to the controller, as it must frame them (station 254/190, target 1/1).
QUESTIONS = [
    ("request_version", 76, dict(target_system=1, target_component=1, command=512, confirmation=0, param1=148.0)),
    ("parameter_read", 20, dict(target_system=1, target_component=1, param_id="BATT_LOW_VOLT", param_index=-1)),
    ("parameter_read_16_chars", 20, dict(target_system=1, target_component=1, param_id="SERVO13_FUNCTION", param_index=-1)),
    ("parameter_list", 21, dict(target_system=1, target_component=1)),
    ("log_list", 117, dict(target_system=1, target_component=1, start=0, end=0xFFFF)),
    ("log_data_request", 119, dict(target_system=1, target_component=1, id=7, ofs=5760, count=5760)),
    ("log_end", 122, dict(target_system=1, target_component=1)),
]


def more_vectors():
    extras = {str(m): crc_extra(m) for m in sorted(DEFS)}
    # The generator's rule reproduces the numbers the Python tools already use.
    for m in (20, 21, 22, 65, 76):
        assert crc_extra(m) == mp.EXTRA[m], "CRC_EXTRA rule differs from the Python tools for %d" % m
    decode = []
    for seq, (name, msgid, values) in enumerate(INSTRUMENTS):
        payload = trimmed(pack(msgid, values))
        mp.EXTRA.setdefault(msgid, crc_extra(msgid))
        assert mp.EXTRA[msgid] == crc_extra(msgid)
        wire = frame(msgid, payload, seq, 1, 1)
        decode.append(dict(name=name, msgid=msgid, seq=seq, frame=wire.hex(), fields=values))
    encode = []
    link = offline_link(seq=40)
    for name, msgid, values in QUESTIONS:
        payload = pack(msgid, values)
        mp.EXTRA.setdefault(msgid, crc_extra(msgid))
        if msgid in (20, 21):
            # The Python tools send these themselves: their frame is the reference.
            seq = link.seq; before = len(link.p.stdin.data)
            link.send(msgid, payload)
            assert link.p.stdin.data[before:] == frame(msgid, payload, seq, 255, 190)
        encode.append(dict(name=name, msgid=msgid, seq=11, frame=frame(msgid, payload, 11, 254, 190).hex(), fields=values))
    return dict(crc_extra=extras, decode=decode, encode=encode)


def main():
    x25 = [dict(data=d.hex(), crc=mp.x25(d)) for d in (b"", b"\x00", b"123456789", bytes(range(256)), HEARTBEAT_GCS + bytes([50]))]
    decode = decode_vectors()
    doc = dict(generator="lab/recordings/make_vectors.py", reference=["bridge/tools/mav_params.py", "lab/reference-pilot/fly_keys.py"],
               crc_extra={str(k): v for k, v in sorted(mp.EXTRA.items())},
               x25=x25, encode=encode_vectors(), decode=decode, streams=stream_vectors(decode), more=more_vectors())
    with open(OUT, "w") as f:
        json.dump(doc, f, indent=1, sort_keys=True); f.write("\n")
    print("wrote %s: %d checksums, %d encode frames, %d decode frames, %d more decode, %d more encode" % (os.path.relpath(OUT, ROOT), len(x25), len(doc["encode"]), len(decode), len(doc["more"]["decode"]), len(doc["more"]["encode"])))


if __name__ == "__main__":
    main()
