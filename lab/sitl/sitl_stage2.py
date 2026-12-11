#!/usr/bin/env python3
"""Stage 2 of the AeroDeck stability plan: controller-side protection, checked in ArduCopter 4.7.3 SITL.

  sitl_stage2.py list
  sitl_stage2.py run [--inst N] NAME [NAME..]     each scenario on a freshly wiped simulator, one after the other

Safety: it starts its own simulator and talks only to 127.0.0.1; it never opens a connection to the aircraft.
The simulator gets the behaviour settings of the real aircraft (failsafes, pilot, landing, EKF sources, battery
thresholds) from params/2026-12-08_before_level.param, as app/tools/sitl_run.sh does, plus each scenario's
candidate values. Simulator memory and DataFlash logs: ~/ardupilot-logs/stage2/<scenario>/; one JSON record per
scenario (commands, events, 10 Hz trace) to docs/audit/2026-12-10/sitl_stage2/.
"""
import json, math, os, re, shutil, socket, struct, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
PROJ = os.path.normpath(os.path.join(HERE, "..", ".."))  # repository root
ROOT = os.path.expanduser(os.environ.get("ARDUPILOT", "~/ardupilot"))
BIN = os.path.join(ROOT, "build/sitl/bin/arducopter")
COPTER_PARM = os.path.join(ROOT, "Tools/autotest/default_params/copter.parm")
SNAPSHOT = os.path.join(PROJ, "hardware/q450-p1/params/q450-p1_2026-12-08_before_level.param")
WORKROOT = os.path.expanduser("~/ardupilot-logs/stage2")
OUT = os.environ.get("STAGE2_OUT", os.path.join(PROJ, "lab", "out", "sitl_stage2"))

KEEP = re.compile(r"^(FS_|RC_OVERRIDE_TIME$|RC_OPTIONS$|RC_FS_TIMEOUT$|RTL_|LAND_|DISARM_DELAY$|ARMING_NEED_LOC$|ARMING_OPTIONS$"
                  r"|ARMING_RUDDER$|ATC_ANGLE_MAX$|ATC_INPUT_TC$|PILOT_|THR_DZ$|TKOFF_|FLTMODE|MAV_GCS_SYSID|BATT_LOW_|BATT_CRT_|BATT_FS_"
                  r"|BATT_ARM_VOLT$|RC[1-4]_(MIN|MAX|TRIM|DZ)$|EK3_SRC1_|FENCE_|AVOID_)")
SIM_BASE = {"SIM_RC_FAIL": 1,          # no RC receiver, as on the aircraft: the ground station's overrides are its RC
            "SIM_BATT_VOLTAGE": 12.4, "SIM_SPEEDUP": 1,
            "EK3_IMU_MASK": 1,         # the Matek F405-HDTE has one IMU: the EKF uses IMU 1 only, as on the aircraft
            "COMPASS_USE2": 0, "COMPASS_USE3": 0,   # and one compass (the GPS module's)
            "LOG_DISARMED": 1}         # whole boot in one log

# Candidate indoor values = AeroDeck's Indoor profile (D65, FlightProfile.indoor: fence 1.7 m, margin 0.5 m).
INDOOR = {"FS_THR_ENABLE": 3, "FS_GCS_ENABLE": 5, "FENCE_ENABLE": 1, "FENCE_TYPE": 1, "FENCE_AUTOENABLE": 0,
          "FENCE_ALT_MAX": 1.7, "FENCE_MARGIN": 0.5, "FENCE_ACTION": 2}
# Compass interference of the real aircraft (onboard log 7, flight #7, F1): mGauss per unit throttle out, body axes.
REAL_SLOPE = (-821.0, 557.0, -1165.0)
REAL_HOVER_THO = 0.30
SITL_HOVER_AMPS = float(os.environ.get("SITL_HOVER_AMPS", "0"))   # measured from base_nogps_cut (BAT.Curr in hover)
SITL_HOVER_THO = float(os.environ.get("SITL_HOVER_THO", "0"))     # and CTUN.ThO in hover

MODES = {"STABILIZE": 0, "ALT_HOLD": 2, "RTL": 6, "LAND": 9, "BRAKE": 17}
MODE_NAME = {v: k for k, v in MODES.items()}
CRC = {0: 50, 1: 124, 11: 89, 20: 214, 22: 220, 23: 168, 29: 115, 30: 39, 66: 148, 70: 124, 74: 20, 76: 152, 77: 143, 253: 83}
LEN = {0: 9, 1: 31, 22: 25, 29: 14, 30: 28, 74: 20, 77: 3, 253: 51}


def x25(data, crc=0xFFFF):
    for b in data:
        t = b ^ (crc & 0xFF); t = (t ^ (t << 4)) & 0xFF
        crc = ((crc >> 8) ^ (t << 8) ^ (t << 3) ^ (t >> 4)) & 0xFFFF
    return crc


def snapshot_behaviour():
    out = {}
    for line in open(SNAPSHOT):
        p = line.strip().split(",")
        if len(p) >= 2 and KEEP.match(p[0]):
            out[p[0]] = float(p[1])
    return out


class Sim:
    def __init__(self, name, params, gps, inst):
        self.name, self.gps = name, gps
        self.work = os.path.join(WORKROOT, name)
        shutil.rmtree(self.work, ignore_errors=True); os.makedirs(self.work)
        merged = snapshot_behaviour(); merged.update(SIM_BASE)
        if not gps: merged["SIM_GPS1_ENABLE"] = 0
        merged.update(params)
        self.params = merged
        with open(os.path.join(self.work, "q450.parm"), "w") as f:
            f.write("# behaviour of the real aircraft (%s) + simulator + scenario\n" % os.path.basename(SNAPSHOT))
            for k, v in merged.items(): f.write("%s %g\n" % (k, v))
        self.proc = subprocess.Popen([BIN, "-w", "--model", "quad", "--speedup", "1", "-I%d" % inst, "--defaults",
                                      "%s,%s" % (COPTER_PARM, os.path.join(self.work, "q450.parm"))],
                                     cwd=self.work, stdout=open(os.path.join(self.work, "sitl.out"), "w"),
                                     stderr=subprocess.STDOUT, start_new_session=True)
        port = 5760 + 10 * inst; t = time.time()
        while True:
            try:
                self.sock = socket.create_connection(("127.0.0.1", port), timeout=1); break
            except OSError:
                if time.time() - t > 20 or self.proc.poll() is not None: raise RuntimeError("simulator did not open port %d" % port)
                time.sleep(0.3)
        self.sock.setblocking(False)
        self.t0 = time.time(); self.buf = b""; self.seq = 0
        self.gcs = int(merged.get("MAV_GCS_SYSID", 255))
        self.link = True; self.sticks = [1500, 1500, 1000, 1500]
        self.last_rc = self.last_hb = self.last_tr = 0.0
        self.mode = None; self.armed = False; self.h = 0.0; self.p0 = None; self.p0s = []
        self.thr = 0; self.climb = 0.0; self.att = (0.0, 0.0, 0.0); self.volt = 0.0
        self.events, self.trace, self.acks, self.params_seen = [], [], [], {}
        self.ev("start", "params: " + ", ".join("%s=%g" % kv for kv in params.items()))
        self.last_press = self.last_req = 0.0

    # ---- MAVLink
    def t(self):
        return round(time.time() - self.t0, 2)

    def ev(self, kind, text):
        self.events.append((self.t(), kind, text))

    def send(self, msgid, payload):
        body = struct.pack("<BBBBBBBBB", len(payload), 0, 0, self.seq, self.gcs, 190, msgid & 255, (msgid >> 8) & 255, msgid >> 16) + payload
        self.seq = (self.seq + 1) & 255
        try:
            self.sock.sendall(b"\xfd" + body + struct.pack("<H", x25(body + bytes([CRC[msgid]]))))
        except BlockingIOError:
            pass

    def cmd(self, command, *p):
        p = list(p) + [0.0] * (7 - len(p))
        self.send(76, struct.pack("<7fHBBB", *p, command, 1, 1, 0))

    def recv(self):
        try:
            while True:
                d = self.sock.recv(65536)
                if not d: break
                self.buf += d
        except (BlockingIOError, InterruptedError):
            pass
        b = self.buf; i = 0
        while i + 12 <= len(b):
            if b[i] != 0xFD: i += 1; continue
            n = b[i + 1]; sig = 13 if b[i + 2] & 1 else 0
            if i + 12 + n + sig > len(b): break
            msgid = b[i + 7] | b[i + 8] << 8 | b[i + 9] << 16
            if msgid in CRC:
                crc = struct.unpack("<H", b[i + 10 + n:i + 12 + n])[0]
                if x25(b[i + 1:i + 10 + n] + bytes([CRC[msgid]])) != crc: i += 1; continue
                if b[i + 5] == 1: self.handle(msgid, b[i + 10:i + 10 + n])
            i += 12 + n + sig
        self.buf = b[i:]

    def handle(self, m, p):
        if m in LEN: p = p + bytes(max(0, LEN[m] - len(p)))
        if m == 0:
            mode, typ, ap, base = struct.unpack_from("<IBBB", p)
            if typ == 6: return
            armed = bool(base & 128)
            if mode != self.mode: self.ev("mode", MODE_NAME.get(mode, str(mode))); self.mode = mode
            if armed != self.armed: self.ev("armed" if armed else "disarmed", ""); self.armed = armed
        elif m == 253:
            self.ev("text", p[1:51].split(b"\0")[0].decode(errors="replace"))
        elif m == 29:
            press = struct.unpack_from("<If", p)[1]; self.last_press = time.time()
            if self.p0 is None:
                self.p0s.append(press)
                if len(self.p0s) >= 40: self.p0 = sum(self.p0s) / len(self.p0s)
            else:
                self.h = 44330.0 * (1 - (press / self.p0) ** (1 / 5.255))
        elif m == 74:
            _, _, _, self.climb, _, self.thr = struct.unpack_from("<ffffhH", p)
        elif m == 30:
            r, pi, y = struct.unpack_from("<Ifff", p)[1:]
            self.att = (math.degrees(r), math.degrees(pi), math.degrees(y))
        elif m == 1:
            self.volt = struct.unpack_from("<IIIHH", p)[4] / 1000.0
        elif m == 77:
            c, r = struct.unpack_from("<HB", p); self.acks.append((self.t(), c, r))
            if c != 511: self.ev("ack", "command %d result %d" % (c, r))
        elif m == 22:
            v, _, _, nm, _ = struct.unpack_from("<fHH16sB", p)
            self.params_seen[nm.rstrip(b"\0").decode()] = v

    # ---- pilot side
    def request_streams(self):
        # Without MAVProxy nothing asks the simulator for data: ask for all streams at 10 Hz (as MAVProxy does) and
        # pressure at 20 Hz; repeated until the pressure messages arrive.
        self.send(66, struct.pack("<HBBBB", 10, 1, 1, 0, 1))
        for msgid, us in ((29, 50000), (74, 100000), (30, 100000), (1, 500000)):
            self.cmd(511, msgid, us)
        self.last_req = time.time()

    def io(self):
        now = time.time()
        if now - self.last_press > 2.0 and now - self.last_req > 3.0: self.request_streams()
        if self.link:
            if now - self.last_rc >= 0.1:
                s = self.sticks
                self.send(70, struct.pack("<8HBB", s[0], s[1], s[2], s[3], 0, 0, 0, 0, 1, 1)); self.last_rc = now
            if now - self.last_hb >= 1.0:
                self.send(0, struct.pack("<IBBBBB", 0, 6, 8, 0, 4, 3)); self.last_hb = now
        self.recv()
        if now - self.last_tr >= 0.1:
            self.trace.append((self.t(), MODE_NAME.get(self.mode, self.mode), int(self.armed), round(self.h, 3), self.thr,
                               round(self.climb, 2), *[round(a, 1) for a in self.att], round(self.volt, 2), int(self.link)))
            self.last_tr = now

    def run(self, secs, until=None):
        end = time.time() + secs
        while time.time() < end:
            self.io()
            if until and until(self): return True
            time.sleep(0.02)
        return False

    def rc(self, thr=None, roll=None, pitch=None, yaw=None):
        for i, v in ((0, roll), (1, pitch), (2, thr), (3, yaw)):
            if v is not None: self.sticks[i] = int(v)

    def cut(self, on=False):
        self.link = on; self.ev("link", "restored" if on else "CUT (no RC override, no heartbeat)")
        if on: self.last_rc = self.last_hb = 0.0

    def set_mode(self, name):
        for _ in range(5):
            self.send(11, struct.pack("<IBB", MODES[name], 1, 1))
            if self.run(1.5, until=lambda s: s.mode == MODES[name]): return True
        self.ev("fail", "mode %s not accepted" % name); return False

    def set_param(self, name, value):
        self.ev("param", "%s=%g" % (name, value))
        for _ in range(3):
            self.send(23, struct.pack("<fBB16sB", float(value), 1, 1, name.encode().ljust(16, b"\0"), 9))
            if self.run(1.0, until=lambda s: abs(s.params_seen.get(name, 1e9) - value) < 1e-3): return True
        self.ev("fail", "param %s not confirmed" % name); return False

    def arm(self, timeout=90, must=True):
        end = time.time() + timeout
        while time.time() < end:
            self.cmd(400, 1)
            if self.run(2.0, until=lambda s: s.armed): return True
        if must: raise RuntimeError("did not arm")
        return False

    def wait_text(self, sub, timeout):
        ok = self.run(timeout, until=lambda s: any(k == "text" and sub in x for _, k, x in s.events))
        if not ok: self.ev("fail", "no text '%s' in %g s" % (sub, timeout))
        return ok

    def ready(self):
        self.run(3)   # baro reference, streams
        if self.gps: self.wait_text("is using GPS", 150)
        else: self.wait_text("EKF3 IMU0 initialised", 60); self.run(5)

    def takeoff(self, h, stick=1750):
        self.set_mode("ALT_HOLD"); self.rc(thr=1000); self.arm(); self.run(1)
        if self.p0 is None: raise RuntimeError("no pressure data: height unknown, not taking off")
        # time cap as a second guard: at 1750 AltHold climbs at about 0.9 m/s (PILOT_SPD_UP 2.5, THR_DZ 100)
        self.rc(thr=stick); ok = self.run(h / 0.5 + 1.0, until=lambda s: s.h >= h); self.rc(thr=1500)
        self.ev("takeoff", "reached %.2f m" % self.h if ok else "did not reach %.2f m" % h); self.run(4)

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass
        self.proc.terminate()
        try:
            self.proc.wait(5)
        except subprocess.TimeoutExpired:
            self.proc.kill()
        logs = sorted(f for f in os.listdir(os.path.join(self.work, "logs")) if f.upper().endswith(".BIN")) if os.path.isdir(os.path.join(self.work, "logs")) else []
        rec = {"scenario": self.name, "gps": self.gps, "params": self.params, "events": self.events, "acks": self.acks,
               "trace_cols": ["t", "mode", "armed", "h_baro", "thr_pct", "climb", "roll", "pitch", "yaw", "volt", "link"],
               "trace": self.trace, "dataflash": [os.path.join(self.work, "logs", f) for f in logs], "t0_wall": self.t0}
        os.makedirs(OUT, exist_ok=True)
        with open(os.path.join(OUT, self.name + ".json"), "w") as f: json.dump(rec, f)
        return rec


# ---------------------------------------------------------------- scenarios
def land_and_end(s, wait=25):
    if s.armed and s.mode != MODES["LAND"]: s.set_mode("LAND")
    s.run(wait, until=lambda s: not s.armed); s.run(2)


def cut_in_hover(s, after=30, h=1.0):
    s.ready(); s.takeoff(h); s.run(5)
    s.cut(); s.run(after, until=lambda s: not s.armed); s.run(3)


def ground_cut(s, mode, thr):
    s.ready(); s.set_mode(mode); s.rc(thr=1000); s.arm(); s.rc(thr=thr); s.run(3)
    s.cut(); s.run(15, until=lambda s: not s.armed); s.run(2)


def fence_althold(s):
    s.ready(); s.takeoff(0.8); s.rc(thr=2000); s.ev("pilot", "full climb stick"); s.run(8); s.rc(thr=1500); s.run(3); land_and_end(s)


def stab_climb(s, stick=1545, secs=10):
    # D60 replica: mid-stick a little above the hover throttle (D60: ThO 0.353 vs about 0.30 needed = +14 %)
    s.ready(); s.set_mode("STABILIZE"); s.rc(thr=1000); s.arm(); s.run(1)
    for k in range(11):
        s.rc(thr=1000 + (stick - 1000) * k / 10); s.run(0.1)
    s.ev("pilot", "stick held at %d" % stick)
    s.run(secs, until=lambda s: s.mode != MODES["STABILIZE"]); s.run(3)
    land_and_end(s, 30)


def freeze_ladder(s):
    s.ready(); s.takeoff(1.0); s.run(3)
    for gap in (0.6, 0.9, 1.2, 1.5, 1.8, 2.2, 3.0):
        s.ev("pilot", "freeze %.1f s" % gap); s.cut(); s.run(gap); s.cut(on=True); s.run(6)
        if s.mode != MODES["ALT_HOLD"]:
            s.ev("result", "failsafe after a %.1f s freeze" % gap); break
    land_and_end(s, 30)


def battery(s):
    s.run(3); s.wait_text("EKF3 IMU0 initialised", 60); s.run(5)
    s.set_param("SIM_BATT_VOLTAGE", 11.2); s.run(4)
    s.set_mode("ALT_HOLD"); s.rc(thr=1000)
    s.ev("result", "arm at 11.2 V: %s" % ("ACCEPTED" if s.arm(8, must=False) else "refused"))
    if s.armed: s.cmd(400, 0, 21196); s.run(2)
    s.set_param("SIM_BATT_VOLTAGE", 12.4); s.run(4)
    s.takeoff(1.0); s.run(3)
    s.set_param("SIM_BATT_VOLTAGE", 10.3)
    s.run(30, until=lambda s: s.mode == MODES["LAND"])
    s.run(30, until=lambda s: not s.armed); s.run(2)


def compass_hover(s):
    s.ready(); s.takeoff(1.0)
    s.ev("pilot", "hover, no yaw input"); s.run(25)
    s.ev("pilot", "climb, descend"); s.rc(thr=1800); s.run(2); s.rc(thr=1500); s.run(4); s.rc(thr=1250); s.run(2)
    s.rc(thr=1500); s.run(10); land_and_end(s, 30)


def k33_bias(s, bias=3.0, hold=6):
    # proxy for the 10:41 height divergence: an accelerometer error in LAND near the floor
    s.ready(); s.takeoff(0.7); s.run(3); s.set_mode("LAND")
    s.run(8, until=lambda s: s.h < 0.3)
    s.set_param("SIM_ACC1_BIAS_Z", bias); s.run(hold); s.set_param("SIM_ACC1_BIAS_Z", 0)
    s.run(30, until=lambda s: not s.armed or s.h > 40)
    if s.armed: s.ev("result", "still armed at %.0f m (baro): forced disarm to end the run" % s.h); s.cmd(400, 0, 21196)
    s.run(2)


def hover_test(s):
    # take-off in ALT_HOLD, release the stick (hold), full climb stick, full descent stick, centre, land
    s.ready(); s.set_mode("ALT_HOLD"); s.rc(thr=1000); s.arm(); s.run(1)
    s.ev("pilot", "take-off stick 1750"); s.rc(thr=1750); s.run(4, until=lambda s: s.h >= 1.0)
    s.ev("pilot", "stick released (centre)"); s.rc(thr=1500); s.run(15)
    s.ev("pilot", "full climb stick"); s.rc(thr=2000); s.run(1.5)
    s.ev("pilot", "stick released (centre)"); s.rc(thr=1500); s.run(5)
    s.ev("pilot", "full descent stick"); s.rc(thr=1000); s.run(1.0)
    s.ev("pilot", "stick released (centre)"); s.rc(thr=1500); s.run(5)
    land_and_end(s, 30)


def vresp(s, tko=False):
    # vertical and attitude response to stick steps in ALT_HOLD (fence raised to 5 m so it does not cut the test)
    s.ready(); s.set_mode("ALT_HOLD"); s.rc(thr=1000); s.arm(); s.run(1)
    if tko:
        s.ev("pilot", "take-off tap 1650 for 0.5 s, then centre"); s.rc(thr=1650); s.run(0.5); s.rc(thr=1500); s.run(10)
    else:
        s.ev("pilot", "take-off stick 1650"); s.rc(thr=1650); s.run(8, until=lambda s: s.h >= 0.6)
        s.ev("pilot", "stick released (centre)"); s.rc(thr=1500); s.run(6)
    s.ev("pilot", "full climb stick"); s.rc(thr=2000); s.run(1.0)
    s.ev("pilot", "stick released (centre)"); s.rc(thr=1500); s.run(6)
    s.ev("pilot", "full descent stick"); s.rc(thr=1000); s.run(1.0)
    s.ev("pilot", "stick released (centre)"); s.rc(thr=1500); s.run(6)
    s.ev("pilot", "roll stick 1600 for 1 s"); s.rc(roll=1600); s.run(1.0)
    s.ev("pilot", "roll released"); s.rc(roll=1500); s.run(4)
    s.ev("pilot", "yaw stick 1700 for 1 s"); s.rc(yaw=1700); s.run(1.0)
    s.ev("pilot", "yaw released"); s.rc(yaw=1500); s.run(10)
    land_and_end(s, 30)


def app_steps(s, climb_pwm=1760, descent_pwm=1160, yaw_pwm=1590):
    # what the app sends: take-off stick held until 0.25 m (then centre: PILOT_TKO_ALT_M or the stick finishes it),
    # app-sized climb and descent steps of 1.5 s, an app-sized yaw step of 2 s
    s.ready(); s.set_mode("ALT_HOLD"); s.rc(thr=1000); s.arm(); s.run(1)
    s.ev("pilot", "take-off stick %d until 0.25 m" % climb_pwm); s.rc(thr=climb_pwm); s.run(8, until=lambda s: s.h >= 0.25)
    s.ev("pilot", "stick released (centre)"); s.rc(thr=1500); s.run(8)
    s.ev("pilot", "app climb %d for 1.5 s" % climb_pwm); s.rc(thr=climb_pwm); s.run(1.5)
    s.ev("pilot", "stick released (centre)"); s.rc(thr=1500); s.run(6)
    s.ev("pilot", "app descent %d for 1.5 s" % descent_pwm); s.rc(thr=descent_pwm); s.run(1.5)
    s.ev("pilot", "stick released (centre)"); s.rc(thr=1500); s.run(6)
    s.ev("pilot", "yaw stick %d for 2 s" % yaw_pwm); s.rc(yaw=yaw_pwm); s.run(2.0)
    s.ev("pilot", "yaw released"); s.rc(yaw=1500); s.run(10)
    land_and_end(s, 30)


# The simulated quad hovers at ThO 0.389. The real one at about 0.30 with MOT_THST_HOVER 0.353 (+18 %): "now" gives
# the simulator the same +18 % error, "true" the right value.
SIM_HOVER = 0.389


def mag_mot():
    if SITL_HOVER_AMPS <= 0: raise RuntimeError("set SITL_HOVER_AMPS (BAT.Curr in hover, from base_nogps_cut)")
    k = REAL_HOVER_THO / SITL_HOVER_AMPS
    return {"SIM_MAG_MOT_X": REAL_SLOPE[0] * k, "SIM_MAG_MOT_Y": REAL_SLOPE[1] * k, "SIM_MAG_MOT_Z": REAL_SLOPE[2] * k}


SCEN = {
    "base_nogps_cut":   (lambda: {}, False, cut_in_hover),
    "base_gps_cut":     (lambda: {}, True, lambda s: cut_in_hover(s, after=45)),
    "indoor_nogps_cut": (lambda: INDOOR, False, cut_in_hover),
    "indoor_gps_cut":   (lambda: INDOOR, True, cut_in_hover),
    "indoor_fence_althold": (lambda: INDOOR, False, fence_althold),
    "base_stab_climb":  (lambda: {}, False, lambda s: stab_climb(s, secs=6)),
    "indoor_stab_climb": (lambda: INDOOR, False, stab_climb),
    "indoor_ground_cut_althold": (lambda: INDOOR, False, lambda s: ground_cut(s, "ALT_HOLD", 1000)),
    "indoor_ground_cut_stab": (lambda: INDOOR, False, lambda s: ground_cut(s, "STABILIZE", 1130)),
    "indoor_freeze":    (lambda: INDOOR, False, freeze_ladder),
    "indoor_battery":   (lambda: dict(INDOOR, BATT_ARM_VOLT=11.4), False, battery),
    "cmp_ref":          (lambda: INDOOR, False, compass_hover),
    "cmp_int":          (lambda: dict(INDOOR, **mag_mot()), False, compass_hover),
    "cmp_off":          (lambda: dict(INDOOR, COMPASS_USE=0, EK3_SRC1_YAW=0, **mag_mot()), False, compass_hover),
    # option C, fitted at hover as one would on the aircraft: cancels the interference at the simulator's hover
    # throttle; the simulator's interference follows current, so away from hover the fit is only approximate
    "cmp_motct":        (lambda: dict(INDOOR, COMPASS_MOTCT=1, **{"COMPASS_MOT_" + a: -REAL_SLOPE[i] * REAL_HOVER_THO / SITL_HOVER_THO
                                      for i, a in enumerate("XYZ")}, **mag_mot()), False, compass_hover),
    "k33_bias":         (lambda: INDOOR, False, k33_bias),
    "v_now":            (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=2.5, PILOT_SPD_DN=0), False, vresp),
    "v_up1":            (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0, PILOT_SPD_DN=0), False, vresp),
    "v_up1_dn05":       (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0, PILOT_SPD_DN=0.5), False, vresp),
    "v_soft":           (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0, PILOT_SPD_DN=0.5, ATC_INPUT_TC=0.2, PILOT_Y_RATE=90), False, vresp),
    "tko_now":          (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0, PILOT_SPD_DN=0.5), False, lambda s: vresp(s, tko=True)),
    "tko_alt":          (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0, PILOT_SPD_DN=0.5, PILOT_TKO_ALT_M=0.8), False, lambda s: vresp(s, tko=True)),
    "tko_alt_slew":     (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0, PILOT_SPD_DN=0.5, PILOT_TKO_ALT_M=0.8, TKOFF_SLEW_TIME=4), False, lambda s: vresp(s, tko=True)),
    "app_now":          (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0, PILOT_SPD_DN=0.5), False, app_steps),
    "app_tko":          (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0, PILOT_SPD_DN=0.5, PILOT_TKO_ALT_M=0.8), False, app_steps),
    "app_tko_thr":      (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0, PILOT_SPD_DN=0.5, PILOT_TKO_ALT_M=0.8, TKOFF_THR_MAX=round(SIM_HOVER + 0.08, 2)), False, app_steps),
    "app_tko_thr_soft": (lambda: dict(INDOOR, FENCE_ALT_MAX=5, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0, PILOT_SPD_DN=0.5, PILOT_TKO_ALT_M=0.8, TKOFF_THR_MAX=round(SIM_HOVER + 0.08, 2), ATC_INPUT_TC=0.2, PILOT_Y_RATE=90), False,
                         lambda s: app_steps(s, yaw_pwm=1500 + 20 + round(30 / 90 * 480))),
    "hover_now":        (lambda: dict(INDOOR, MOT_THST_HOVER=round(SIM_HOVER * 0.3534 / 0.30, 3), MOT_HOVER_LEARN=2, PILOT_SPD_UP=2.5), False, hover_test),
    "hover_true":       (lambda: dict(INDOOR, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=2.5), False, hover_test),
    "hover_true_slow":  (lambda: dict(INDOOR, MOT_THST_HOVER=SIM_HOVER, MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0), False, hover_test),
    "hover_now_slow":   (lambda: dict(INDOOR, MOT_THST_HOVER=round(SIM_HOVER * 0.3534 / 0.30, 3), MOT_HOVER_LEARN=2, PILOT_SPD_UP=1.0), False, hover_test),
    "k33_short":        (lambda: INDOOR, False, lambda s: k33_bias(s, hold=1.5)),
    "k33_gate":         (lambda: dict(INDOOR, EK3_HGT_I_GATE=1000), False, k33_bias),
    "k33_nse":          (lambda: dict(INDOOR, EK3_ALT_M_NSE=1.0), False, k33_bias),
    "k33_gate_nse":     (lambda: dict(INDOOR, EK3_HGT_I_GATE=1000, EK3_ALT_M_NSE=1.0), False, k33_bias),
    "k33_short_nse":    (lambda: dict(INDOOR, EK3_ALT_M_NSE=1.0), False, lambda s: k33_bias(s, hold=1.5)),
    "k33_short_gate_nse": (lambda: dict(INDOOR, EK3_HGT_I_GATE=1000, EK3_ALT_M_NSE=1.0), False, lambda s: k33_bias(s, hold=1.5)),
}


def main():
    a = sys.argv[1:]
    if not a or a[0] == "list":
        print("\n".join(SCEN)); return
    inst = 3
    if "--inst" in a:
        i = a.index("--inst"); inst = int(a[i + 1]); del a[i:i + 2]
    assert inst >= 1, "instance 0 (port 5760) is left to the app sessions' simulator"
    for name in a[1:]:
        params, gps, fn = SCEN[name]
        s = Sim(name, params(), gps, inst); err = None
        try:
            fn(s)
        except Exception as e:   # record and go on with the next scenario
            err = repr(e); s.ev("fail", err)
        rec = s.close()
        modes = [x for _, k, x in rec["events"] if k == "mode"]
        print("%-26s %s modes %s, %d events, %d logs%s" % (name, time.strftime("%H:%M:%S"), "->".join(modes),
              len(rec["events"]), len(rec["dataflash"]), "  ERROR " + err if err else ""), flush=True)


if __name__ == "__main__":
    main()
