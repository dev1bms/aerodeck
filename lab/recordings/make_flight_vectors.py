#!/usr/bin/env python3
"""Recordings of ground/fly_keys.py for the Swift flight tests (stage A3.0).

  python3 -B tools/make_flight_vectors.py     writes AeroDeckCore/Tests/AeroDeckCoreTests/Vectors/flight/*.json.z

The Swift flight loop (`FlightLoop`) and aircraft link (`FlightDrone`) are fly_keys.py moved line by line. To prove
that they decide the same, the REAL Python functions are run here and everything they do is written down in order:

- "loop" recordings: `fly_keys.fly()` against the fake aircraft models of the simulation scripts that were used while
  fly_keys.py was written (height hold, arrows, turning, jump, payload, lost link, dead connection). Each recording
  lists every wait for a key, every call into the aircraft with what it answered, every line shown and every log row.
- "drone" recordings: `fly_keys.Drone` on a pretend connection: every byte it writes and every byte it is given.

The Swift tests replay a recording and fail on the first call, byte, line or log row that differs.

Nothing here opens a socket or starts a program: time, the keyboard, the terminal and the `nc` connection are all
replaced inside this process, and starting a process is made an error. Time is a counter (it starts at 1000 s and only
moves when the code under test waits), so a recording is the same on every run.
"""
import argparse, json, os, random, struct, subprocess, sys, types, zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "bridge", "tools"))
sys.path.insert(0, os.path.join(ROOT, "lab", "reference-pilot"))
sys.argv = ["x"]
import mav_params as mp      # noqa: E402
import fly_keys as fk        # noqa: E402

OUT = os.path.join(ROOT, "core", "Tests", "AeroDeckCoreTests", "Vectors", "flight")


def no_process(*a, **k): raise RuntimeError("this script must never start a program")
subprocess.Popen = no_process; subprocess.run = no_process


class Clock:
    """Stands in for the `time` module."""
    def __init__(s): s.t = 1000.0
    def time(s): return s.t
    def sleep(s, x): s.t += x
    def strftime(s, f): return "2026-01-01_000000"

time = Clock()                # the fake aircraft below read this clock
fk.time = time; mp.time = time


# ---------------------------------------------------------------------------------------------------------------------
# Fake aircraft: the models of the simulation scripts (sim_hold, sim_jump, sim_payload, sim_link, sim_link2), unchanged
# except that every number they hand to fly() has the type the real Drone gives (motor command: whole percent).

class Hold:
    """sim_hold.py: a crude model of ALT_HOLD (stick -> climb rate). Not the real controller."""
    l = type('L', (), {'name': 'fake'})()
    def __init__(s, bias=0.0, lost=None):
        s.volt = 11.1; s.roll = s.pitch = 0.0; s.armed = False; s.hb_t = time.time(); s.texts = []; s.mode = 0
        s.sent = []; s.stops = 0; s.alt = 100.3; s.alt_t = time.time(); s.climb = 0.0; s.vib = 12.0; s.clip = 0; s.out = 0
        s.h = 0.0; s.v = 0.0; s.pwm = 1000; s.t = time.time(); s.hmax = 0.0; s.vtd = 0.0; s.bias = bias; s.lost = lost; s.t0 = time.time(); s.gone = False; s.modes = []
    def param(s, n): return {"PILOT_SPD_UP": 2.5, "PILOT_SPD_DN": 0.0, "THR_DZ": 100.0, "PILOT_Y_RATE": 202.5, "RC4_DZ": 20.0}.get(n)
    def cmd(s, c, *p):
        if c == 176: s.mode = int(p[1]); s.modes.append(s.mode)
        if c == 400:
            if p and p[0]: s.armed = True; s.alt = 100.0 + random.uniform(-0.2, 0.2); s.base = s.alt
            elif s.h <= 0.01: s.armed = False
    def poll(s):
        now = time.time(); dt = now - s.t; s.t = now; s.hb_t = now
        if s.armed:
            ctrl = max(0.0, 1000.0 * (s.pwm - 1030) / 970.0); mid = 484.5
            if s.mode == 9: vc = -0.5
            elif s.mode == 2: vc = 2.5 * (ctrl - mid - 100) / (1000 - mid - 100) if ctrl > mid + 100 else 2.5 * (ctrl - (mid - 100)) / (mid - 100) if ctrl < mid - 100 else 0.0
            else: vc = 0.0
            dv = max(-2.5 * dt, min(2.5 * dt, vc - s.v)); s.v += dv; hb = s.h; s.h += s.v * dt
            if s.h <= 0:
                if hb > 0: s.vtd = max(s.vtd, -s.v)
                if hb > 0: s.t_td = now
                s.h = 0.0; s.v = max(0.0, s.v)
                if s.mode == 9 and now - getattr(s, "t_td", now) > 1.5: s.armed = False
            s.vib = 33.0 if now - getattr(s, "t_td", 0) < 0.6 else 6.0
            s.hmax = max(s.hmax, s.h); s.out = 45 if s.h > 0 else 12
            if getattr(s, 'nolift', False) and s.pwm > 1500: s.h = 0.0; s.v = 0.0; s.ramp = getattr(s, 'ramp', 10) + 45 * dt; s.out = min(100, int(s.ramp)); s.outmax = max(getattr(s, 'outmax', 0), s.out)
        if s.lost and now - s.t0 > s.lost: s.gone = True
        if not s.gone:
            s.alt = getattr(s, "base", s.alt) + (s.h + s.bias * (s.h > 0.05) + random.gauss(0, 0.03) if s.armed else 0); s.alt_t = now; s.climb = s.v
    def override(s, r, p, t, y): s.pwm = t; s.sent.append((time.time(), t))
    def stop(s): s.stops += 1; s.armed = False
    def release(s): pass
    def reconnect(s): pass


class Jump:
    """sim_jump.py: Stabilize, no physics; arms and disarms on command."""
    def __init__(s):
        s.volt = 11.1; s.roll = 0.0; s.pitch = 0.0; s.armed = False; s.hb_t = time.time(); s.texts = []; s.mode = 0
        s.sent = []; s.stops = 0; s.alt = 100.0; s.climb = 0.0; s.vib = 12.0; s.clip = 0; s.alt_t = time.time(); s.out = 0
    def cmd(s, c, *p):
        if c == 400: s.armed = bool(p and p[0])
    def param(s, n): return None
    def poll(s): s.hb_t = time.time(); s.alt_t = s.hb_t
    def override(s, r, p, t, y): s.sent.append((time.time(), t))
    def stop(s): s.stops += 1; s.armed = False
    def release(s): pass
    def reconnect(s): pass


class LowBaro(Hold):
    """K42 (D83): in the air, the barometer reads 0.5 m low for 2 s (propeller wash, flight B32) while the motors work
    at 55 %. Before K42 the no-lift rule cut the motors here, in the air."""
    def poll(s):
        super().poll()
        if s.armed and s.h > 0.05 and not hasattr(s, "t_air"): s.t_air = time.time()
        if s.armed and hasattr(s, "t_air") and 3.0 <= time.time() - s.t_air <= 5.0:
            s.out = 55
            if not s.gone: s.alt -= 0.5


class Washed(Hold):
    """D86 (F4): the aircraft never leaves the floor (held down) and for the first 2 s after the take-off key the
    barometer reads 0.6 m high (propeller air, the aircraft standing still) at 40 % output; then the reading is right
    again and the output climbs past the no-lift limit. K42 alone took the high reading for a lift and never cut."""
    def poll(s):
        super().poll()
        if s.armed and s.pwm > 1500 and not hasattr(s, "t_j"): s.t_j = time.time(); s.t_td = s.t_j   # LAND disarms it on the floor
        if s.armed and hasattr(s, "t_j"):
            s.h = 0.0; s.v = 0.0; s.climb = 0.0; s.vib = 6.0
            if time.time() - s.t_j <= 2.0:
                s.out = 40
                if not s.gone: s.alt = s.base + 0.6
            else:
                s.out = 55
                if not s.gone: s.alt = s.base


class Fall(Hold):
    """D86: 3 s after lift-off a propeller hits something (vibration 45, clipping), the aircraft drops to the floor at
    3 m/s and stays there upright and held, the controller asking 55 % (over the no-lift limit, under the 60 % one).
    K42 alone kept the no-lift cut off after the lift and left the motors running on the floor."""
    def poll(s):
        super().poll()
        now = time.time()
        if s.armed and s.h > 0.05 and not hasattr(s, "t_air"): s.t_air = now
        if s.armed and hasattr(s, "t_air") and now - s.t_air >= 3.0:
            if not hasattr(s, "t_hit"): s.t_hit = now; s.clip += 3; s.fall_from = s.h
            k = now - s.t_hit
            s.h = max(0.0, s.fall_from - 3.0 * k); s.v = -3.0 if s.h > 0 else 0.0; s.climb = s.v
            s.vib = 45.0 if k < 0.3 else 33.0 if s.h == 0 and k < 1.0 else 6.0
            s.out = 55
            if not s.gone: s.alt = s.base + s.h + random.gauss(0, 0.03)


class Gust(Hold):
    """D89: 3 s after lift-off, at about 0.6 m, a knock (a gust, a brush against something) tilts the aircraft 24 deg for
    0.4 s with vibration 30, while the barometer reads 0.5 m low (propeller wash near the floor). Before D89 the low
    reading made 20 deg the limit and the motors were cut in the air; now it rights itself and lands with l."""
    def poll(s):
        super().poll()
        now = time.time()
        if s.armed and s.h > 0.05 and not hasattr(s, "t_air"): s.t_air = now
        if s.armed and hasattr(s, "t_air") and 3.0 <= now - s.t_air <= 3.4:
            s.roll = 24.0; s.vib = 30.0
            if not s.gone: s.alt -= 0.5
        elif s.armed and hasattr(s, "t_air") and 3.4 < now - s.t_air <= 5.0:
            s.roll = 0.0
            if not s.gone and now - s.t_air <= 4.0: s.alt -= 0.5


class LandBump(Hold):
    """D89: 1 s into a landing from about 1.2 m (still about 0.7 m up) a vibration burst of 30 for 0.3 s while the
    barometer reads 0.4 m low. Before D89 that was taken for the touchdown and the motors were cut in the air; now the
    descent is still going on, so it lands and the real touchdown ends it."""
    def poll(s):
        super().poll()
        now = time.time()
        if s.armed and s.mode == 9 and not hasattr(s, "t_l"): s.t_l = now
        if s.armed and hasattr(s, "t_l") and 1.0 <= now - s.t_l <= 1.3 and s.h > 0.3:
            s.vib = 30.0
            if not s.gone: s.alt -= 0.4


class Payload(Hold):
    """sim_payload.py: a load that needs 80 % in the air."""
    heavy = False
    def poll(s):
        super().poll()
        if s.heavy and s.armed and s.h > 0.05 and s.mode != 9: s.out = 80


class Link(Hold):
    """sim_link.py. stall = (from, to) seconds after the start; kind 'hb' = only heartbeats missing, 'all' = nothing
    arrives and nothing sent gets through; after 1.5 s of a full stall the fake controller switches to LAND."""
    def __init__(s, stall=None, kind="all"):
        super().__init__(); s.t_start = time.time(); s.stall = stall; s.kind = kind; s.rx_t = time.time(); s.stops = []; s.t_modes = []; s.fs = False
    def _in(s):
        t = time.time() - s.t_start; return bool(s.stall) and s.stall[0] <= t < s.stall[1]
    def cmd(s, c, *p):
        if s._in() and s.kind == "all": return
        if c == 176: s.t_modes.append((round(time.time() - s.t_start, 1), int(p[1])))
        super().cmd(c, *p)
    def override(s, r, p, t, y=1500):
        if s._in() and s.kind == "all": return
        s.pwm = t
    def stop(s):
        s.stops.append((round(time.time() - s.t_start, 1), round(s.h, 2), "in stall" if s._in() and s.kind == "all" else "link up"))
        if not (s._in() and s.kind == "all"): s.armed = False
    def poll(s):
        keep = (s.hb_t, s.rx_t, s.alt_t, s.vib, s.climb)
        super().poll(); s.rx_t = time.time()
        if s._in():
            s.hb_t = keep[0]
            if s.kind == "all":
                s.rx_t, s.alt_t, s.vib, s.climb = keep[1], keep[2], keep[3], keep[4]
                if time.time() - s.t_start - s.stall[0] > 1.5 and s.armed and not s.fs: s.mode = 9; s.fs = True


SEEN = ("armed", "mode", "alt", "alt_t", "climb", "vib", "clip", "out", "volt", "roll", "pitch")

class View:
    """sim_link2.py: a connection that dies for good and a bridge that is reachable again later. fly() sees only what
    arrives (View); the aircraft (Link) goes on by itself. `revive` and `stop` are the real methods of fly_keys.Drone."""
    dead_at = 5.0; back_at = None; own_fs = False
    revive = fk.Drone.revive; stop = fk.Drone.stop
    l = type('L', (), {'name': 'fake'})()
    def __init__(s, *_):
        s.air = Link(); s.t_start = time.time(); s.ok = True; s.was_dead = False; s.t_rec = 0.0; s.n_rec = 0; s.t_ok = None
        s.texts = []; s.cuts = []; s.lands = []; s.lost_cmds = 0; s.hb_t = s.rx_t = time.time()
        for k in SEEN: setattr(s, k, getattr(s.air, k))
    def T(s): return time.time() - s.t_start
    def param(s, n): return s.air.param(n)
    def reconnect(s):
        s.n_rec += 1
        if not s.ok and s.back_at is not None and s.T() >= s.back_at: s.ok = True; s.t_ok = round(s.T(), 1)
    def cmd(s, c, *p):
        if not s.ok: s.lost_cmds += 1; return
        if c == 176 and int(p[1]) == 9: s.lands.append(round(s.T(), 1))
        if c == 400 and len(p) > 1 and p[1] == 21196: s.cuts.append((round(s.T(), 1), round(s.air.h, 2))); s.air.armed = False; return
        s.air.cmd(c, *p)
    def override(s, r, p, t, y=1500):
        if s.ok: s.air.pwm = t
    def release(s): pass
    def poll(s):
        if s.ok and not s.was_dead and s.T() >= s.dead_at: s.ok = False; s.was_dead = True
        s.air.poll()
        if not s.ok and s.own_fs and s.T() - s.dead_at > 1.5 and s.air.armed: s.air.mode = 9
        if s.ok:
            for k in SEEN: setattr(s, k, getattr(s.air, k))
            s.hb_t = s.rx_t = time.time()


class Events(Hold):
    """Hold, plus things that happen at a set time after the start: `at` = [(seconds, attribute, value)] set on the
    aircraft and kept ("baro": the height reading jumps by that much), and `pipe` = (from, to): the connection is broken, a stick command raises BrokenPipeError."""
    def __init__(s, at=(), pipe=None, never_arm=False):
        super().__init__(); s.at = sorted(at); s.pipe = pipe; s.never_arm = never_arm; s.rx_t = time.time(); s.n_rec = 0; s.t_rec = 0.0; s.keep = {}
    def cmd(s, c, *p):
        if c == 400 and p and p[0] and s.never_arm: s.texts.append("PreArm: test refusal"); return
        super().cmd(c, *p)
    def poll(s):
        super().poll(); s.rx_t = time.time()
        while s.at and time.time() - s.t0 >= s.at[0][0]:
            _, k, v = s.at.pop(0)
            if k == "baro": s.base += v            # the barometer reading jumps up by v metres and stays there
            else: s.keep[k] = v
        for k, v in s.keep.items(): setattr(s, k, v)
    def override(s, r, p, t, y):
        if s.pipe and s.pipe[0] <= time.time() - s.t0 < s.pipe[1]: raise BrokenPipeError("pretend")
        super().override(r, p, t, y)
    def reconnect(s): s.n_rec += 1
    revive = fk.Drone.revive


# ---------------------------------------------------------------------------------------------------------------------
# Recording fly()

FIELDS = ("armed", "mode", "roll", "pitch", "volt", "alt", "alt_t", "climb", "vib", "clip", "out", "hb_t", "rx_t", "n_rec")
DEFAULTS = dict(dry=False, max=60.0, min_volt=10.9, tilt=6.0, max_tilt=35.0, trim_roll=0.0, trim_pitch=0.0, jump=50.0, max_time=60.0, hold=True,
                ceil=1.2, jump_height=0.6, climb=0.4, gain=0.7, touch_vib=20.0, lift_max=50.0, tap=0.3, yaw_rate=30.0)


def snapshot(d):
    s = {k: getattr(d, k, 0.0 if k == "rx_t" else 0 if k == "n_rec" else None) for k in FIELDS}
    s["texts"] = list(d.texts)
    return s


def record_loop(name, make, keys, seed=1, **settings):
    random.seed(seed); time.t = 1000.0
    d = make(); ev = []; depth = [0]; last = snapshot(d)
    a = argparse.Namespace(**DEFAULTS)
    for k, v in settings.items(): setattr(a, k, v)
    ev.append(["start", time.t, dict(last), getattr(getattr(d, "l", None), "name", "?")])

    def delta():
        now = snapshot(d); out = {k: v for k, v in now.items() if v != last[k]}; last.update(now); return out

    def wrap(method, fn):
        def w(*args, **kw):
            top = depth[0] == 0; depth[0] += 1; ret = None
            try: ret = fn(*args, **kw)
            except BaseException: ret = "raise"; raise
            finally:
                depth[0] -= 1
                if top: ev.append(["call", method, list(args) + [kw[k] for k in sorted(kw)], ret, time.t, delta()])
            return ret
        return w
    for m in ("param", "cmd", "poll", "override", "stop", "release"): setattr(d, m, wrap(m, getattr(d, m)))
    setattr(d, "revive", wrap("revive", getattr(d, "revive", lambda *x, **k: False)))

    queue = []; t = time.t
    for delay, k in keys: t += delay; queue.append((t, k))
    ready = [""]; ended = ["quit"]

    def select(r, w, x, timeout):
        if queue and queue[0][0] <= time.t + timeout:
            time.t = max(time.t, queue[0][0])
            if queue[0][1] == "^C":
                queue.pop(0); ended[0] = "interrupted"; ev.append(["select", time.t, "", True]); raise KeyboardInterrupt
            ready[0] = ""
            while queue and queue[0][0] <= time.t and queue[0][1] != "^C": ready[0] += queue.pop(0)[1]
            ev.append(["select", time.t, ready[0], False]); return (r, [], [])
        if not queue and time.t - t > 45: raise RuntimeError("%s: still running 45 s after its last key" % name)
        time.t += timeout; ev.append(["select", time.t, "", False]); return ([], [], [])

    class Os:
        def __getattr__(s, n): return getattr(os, n)
        def read(s, fd, n): return ready[0].encode()
        def makedirs(s, *a, **k): pass

    class Screen:
        line = ""
        def write(s, x):
            if x.startswith("\r\033[K"):
                body = x[4:]
                if not body.endswith("\n"): ev.append(["status", body])
                elif body.startswith("---- KEYS"): ev.append(["keys", body[:-1].split("\n")])
                else: ev.append(["say", body[:-1]])
            else:
                s.line += x
                while "\n" in s.line:
                    line, s.line = s.line.split("\n", 1)
                    if line: ev.append(["say", line])
        def flush(s): pass

    class Log:
        first = True
        def write(s, x):
            ev.append(["header" if s.first else "row", x.rstrip("\n")]); s.first = False
        def flush(s): pass

    class Stdin:
        def fileno(s): return 0

    saved = (fk.select, fk.os, fk.termios, fk.tty, sys.stdout, sys.stdin)
    fk.select = types.SimpleNamespace(select=select); fk.os = Os()
    fk.termios = types.SimpleNamespace(tcgetattr=lambda fd: None, tcsetattr=lambda *x: None, TCSADRAIN=0)
    fk.tty = types.SimpleNamespace(setcbreak=lambda fd: None)
    fk.open = lambda *x: Log()
    sys.stdout = Screen(); sys.stdin = Stdin()
    try:
        fk.fly(d, a)
    except SystemExit as e:
        ended[0] = "refused"; ev.append(["exit", str(e)])
    finally:
        fk.select, fk.os, fk.termios, fk.tty, sys.stdout, sys.stdin = saved; del fk.open
    rows = [e[1] for e in ev if e[0] == "row"]; notes = []
    for r in rows:
        n = r.split(",", 16)[16]
        if not notes or notes[-1] != n: notes.append(n)
    result = dict(
        end=ended[0], turns=len(rows),
        forced_stops=sum(1 for e in ev if e[0] == "call" and e[1] == "stop"),
        modes_asked=[e[2][2] for e in ev if e[0] == "call" and e[1] == "cmd" and e[2][0] == 176],
        arms=sum(1 for e in ev if e[0] == "call" and e[1] == "cmd" and e[2][:2] == [400, 1]),
        armed_turns=sum(1 for r in rows if r.split(",")[1] == "1"),
        max_throttle_pwm=max([e[2][2] for e in ev if e[0] == "call" and e[1] == "override"] or [0]),
        notes=notes)
    return dict(kind="loop", name=name, settings=vars(a), events=ev, result=result), d


# ---------------------------------------------------------------------------------------------------------------------
# Recording Drone

def frame(msgid, payload, seq=0, sysid=1, compid=1):
    body = struct.pack("<BBBBBBBBB", len(payload), 0, 0, seq, sysid, compid, msgid & 255, (msgid >> 8) & 255, msgid >> 16) + payload
    return b"\xfd" + body + struct.pack("<H", mp.x25(body + bytes([mp.EXTRA[msgid]])))


class World:
    """The pretend connection and controller. `acks`: COMMAND_ACKs come back. `udp_silent`: nothing ever arrives on
    a UDP link; `silent_after`: the same from that many seconds on. `broken`: (from, to) every write raises BrokenPipeError. `params`: name -> (value, answered from try n)."""
    def __init__(s, acks=True, udp_silent=False, broken=None, params=None, extra=(), silent_after=None):
        s.ev = []; s.acks = acks; s.udp_silent = udp_silent; s.broken = broken; s.params = params or {}; s.silent_after = silent_after
        s.armed = False; s.mode = 0; s.t0 = time.t; s.asked = {}; s.links = 0; s.extra = sorted(extra); s.seq = 0

    def quiet(s, udp):
        return udp and (s.udp_silent or (s.silent_after is not None and time.t - s.t0 >= s.silent_after))

    def link(s, udp):
        world = s; n = s.links; s.links += 1; s.ev.append(["link", time.t, udp])

        class Pipe:
            def __init__(p): p.out = b""; p.t_hb = 0.0
            def write(p, data):
                if world.broken and world.broken[0] <= time.t - world.t0 < world.broken[1]:
                    world.ev.append(["write", time.t, n, data.hex(), True]); raise BrokenPipeError("pretend")
                world.ev.append(["write", time.t, n, data.hex(), False])
                if world.quiet(udp): return
                msgid = data[7] | data[8] << 8 | data[9] << 16; payload = data[10:-2]
                if msgid == 76:
                    *q, command, _, _, _ = struct.unpack("<7fHBBB", payload)
                    if command == 400: world.armed = q[0] == 1
                    elif command == 176: world.mode = int(q[1])
                    if world.acks: p.out += world.frame(77, struct.pack("<HB", command, 0))
                elif msgid == 20:
                    name = payload[4:20].rstrip(b"\0").decode(); world.asked[name] = world.asked.get(name, 0) + 1
                    value, from_try = world.params.get(name, (None, 0))
                    if value is not None and world.asked[name] >= from_try:
                        p.out += world.frame(22, struct.pack("<fHH", value, 900, 7) + mp.name16(name) + bytes([9]))
            def read(p, size):
                if world.quiet(udp): world.ev.append(["read", time.t, n, ""]); return None
                if time.t - p.t_hb >= 1.0:
                    p.t_hb = time.t; p.out += world.frame(0, struct.pack("<IBBBBB", world.mode, 2, 3, 128 if world.armed else 0, 4, 3))
                while world.extra and time.t - world.t0 >= world.extra[0][0]: p.out += world.extra.pop(0)[1]
                data, p.out = p.out, b""
                world.ev.append(["read", time.t, n, data.hex()]); return data or None

        class Proc:
            def __init__(q): q.stdin = q.stdout = Pipe()
            def kill(q): world.ev.append(["close", time.t, n])
            def wait(q, timeout=None): pass

        class L(mp.Link):
            name = "UDP 14550" if udp else "TCP 5760"
            def __init__(l, host, port=0): l.p = Proc(); l.buf = b""; l.seq = 0
        return L

    def frame(s, msgid, payload):
        s.seq = (s.seq + 1) & 255; return frame(msgid, payload, s.seq)


def drone_state(d):
    return dict(armed=d.armed, mode=d.mode, roll=d.roll, pitch=d.pitch, volt=d.volt, alt=d.alt, climb=d.climb, vib=d.vib, clip=d.clip, out=d.out,
                n_rec=d.n_rec, udp=d.udp, texts=list(d.texts), acks=len(d.acks), rc=list(d.rc) if d.rc else None, health=d.health,
                fc=list(d.fc) if d.fc else None, link=d.l.name)


def record_drone(name, steps, link="udp", **world):
    time.t = 1000.0
    w = World(**world); fk.UdpLink = lambda host: w.link(True)(host); fk.QuietLink = lambda host: w.link(False)(host)
    d = fk.Drone("pretend", link); out = sys.stdout; sys.stdout = types.SimpleNamespace(write=lambda x: None, flush=lambda: None)
    try:
        for step in steps:
            op, args = step[0], step[1:]
            ret = None
            if op == "spin":
                t = time.t
                while time.t - t < args[0]: d.poll(); time.sleep(0.05)
            elif op == "connect":
                try: d.connect(); ret = True
                except SystemExit: ret = False
            elif op == "fc": d.fc = (1, 1); d.rx_t = d.hb_t = time.t
            elif op == "cmd": d.cmd(*args)
            elif op == "override":
                try: d.override(*args)
                except BrokenPipeError: ret = "raise"
            elif op == "param": ret = d.param(*args)
            elif op == "revive": ret = d.revive(*args)
            elif op == "sleep": time.sleep(args[0])
            else: getattr(d, op)(*args)
            w.ev.append(["did", time.t, op, ret, drone_state(d)])
    finally:
        sys.stdout = out
    return dict(kind="drone", name=name, link=link, steps=steps, events=w.ev,
                result=dict(controller_armed=w.armed, controller_mode=w.mode, links=w.links))


# ---------------------------------------------------------------------------------------------------------------------
# The cases

UP = [(0.3, "a"), (0.5, "a"), (0.8, "j")]                         # height hold: in the air from about 2 s
R, L_, U, D = "\x1b[C", "\x1b[D", "\x1b[A", "\x1b[B"


def loops():
    hold = lambda **k: (lambda: Hold(**k))
    def nolift():
        d = Hold(); d.nolift = True; return d
    def payload(heavy=False, nolift=False):
        def make():
            d = Payload(); d.heavy = heavy; d.nolift = nolift; return d
        return make
    old = dict(tilt=4.0, gain=1.0)                 # the options sim_hold.py and sim_jump.py were run with
    stab = dict(old, hold=False)
    view = lambda **k: (lambda: type("V", (View,), k)())
    return [
        # sim_hold.py
        ("hold_1_w_from_ground_then_land", hold(), [(0.3, "a"), (0.5, "a"), (0.8, "w"), (4.0, "w")] + [(0.25, "w")] * 9 + [(5.0, "l"), (6.0, "q")], old),
        ("hold_2_j_then_s_four_times", hold(), [(0.3, "a"), (0.5, "a"), (0.8, "j"), (4.0, "s"), (0.3, "s"), (0.3, "s"), (0.3, "s"), (6.0, "q")], old),
        ("hold_3_take_off_that_does_not_lift", nolift, [(0.3, "a"), (0.5, "a"), (0.8, "j"), (5.0, "q")], old),
        ("hold_4_low_barometer_in_the_air", LowBaro, UP + [(8.0, "l"), (6.0, "q")], {}),
        ("hold_5_high_barometer_on_the_floor_then_stuck", Washed, [(0.3, "a"), (0.5, "a"), (0.8, "j"), (6.0, "q")], {}),
        ("hold_6_hit_and_fall_to_the_floor", Fall, UP + [(9.0, "q")], {}),
        ("hold_7_knock_in_the_air_with_a_low_reading", Gust, UP + [(6.0, "l"), (6.0, "q")], {}),
        ("hold_8_vibration_burst_while_landing_in_the_air", LandBump, UP + [(2.5, "w")] + [(0.3, "w")] * 5 + [(3.0, "l"), (8.0, "q")], {}),
        # sim_arrow2.py, sim_yaw.py
        ("arrows_tap_hold_release", hold(), UP + [(3.0, R), (2.0, R), (0.4, R)] + [(0.09, R)] * 15 + [(2.0, L_), (1.0, U), (1.0, D), (1.5, "l"), (5.0, "q")], {}),
        ("yaw_ground_tap_hold_arabic", hold(), [(0.3, "a"), (0.5, "a"), (0.6, "x"), (0.5, "j"), (3.0, "x"), (2.0, "z"), (0.4, "z")] + [(0.09, "z")] * 15 + [(2.0, "ء"), (1.5, "l"), (5.0, "q")], {}),
        # sim_jump.py (Stabilize)
        ("jump_A_ramp_w_w_s_j_then_b", Jump, [(0.3, "a"), (0.5, "j"), (2.0, "w"), (0.3, "w"), (0.3, "s"), (0.5, "j"), (1.0, "b"), (0.5, "q")], stab),
        ("jump_B_stop_during_the_ramp", Jump, [(0.3, "a"), (0.5, "j"), (0.4, "b"), (1.0, "q")], stab),
        ("jump_C_dry_run", Jump, [(0.3, "a"), (0.5, "j"), (1.6, "b"), (0.5, "q")], dict(stab, dry=True)),
        ("jump_D_j_while_disarmed", Jump, [(0.3, "j"), (0.8, "q")], stab),
        ("jump_E_arabic_layout", Jump, [(0.3, "ش"), (0.5, "ت"), (1.5, "ص"), (0.3, "س"), (0.5, "لا"), (0.5, "ض")], stab),
        ("jump_F_time_limit", Jump, [(0.3, "a"), (0.5, "j"), (9.0, "q")], dict(stab, max_time=3.0)),
        ("jump_G_only_b_stops", Jump, [(0.3, "a"), (0.5, "j"), (1.6, "d"), (0.2, " "), (0.2, "x"), (0.2, "\x1b[1;2B"), (0.2, "\x1bOP"), (0.2, "g"), (0.2, "h"), (0.2, "\x1b"), (0.2, "ل"), (0.2, "ا"), (0.2, "c"), (0.2, "v"), (0.2, "n"), (0.2, "\r"), (0.2, "q"), (0.6, "لا"), (0.8, "q")], stab),
        ("jump_H_land_key_ramps_down", Jump, [(0.3, "a"), (0.5, "j"), (2.0, "l"), (5.0, "q")], stab),
        ("jump_I_ctrl_c_while_armed", Jump, [(0.3, "a"), (0.5, "j"), (2.0, "^C")], stab),
        ("jump_J_quit_refused_while_armed", Jump, [(0.3, "a"), (0.5, "j"), (1.5, "q"), (0.5, "q"), (0.5, "ﻻ"), (0.5, "q")], stab),
        # sim_payload.py
        ("payload_A_never_lifts", payload(nolift=True), UP + [(7.0, "b"), (1.5, "q")], dict(payload=True)),
        ("payload_B_never_lifts_without_flag", payload(nolift=True), UP + [(7.0, "b"), (1.5, "q")], {}),
        ("payload_C_80_percent_in_the_air", payload(heavy=True), UP + [(7.0, "l"), (6.0, "q")], dict(payload=True)),
        ("payload_D_80_percent_without_flag", payload(heavy=True), UP + [(7.0, "l"), (6.0, "q")], {}),
        ("payload_E_normal_load", payload(), UP + [(4.0, "l"), (6.0, "q")], dict(payload=True)),
        ("payload_F_without_hold_refused", payload(), [(0.3, "q")], dict(payload=True, hold=False)),
        ("hold_with_dry_refused", hold(), [(0.3, "q")], dict(dry=True)),
        # sim_link.py
        ("link_A_heartbeats_missing_3s", lambda: Link((5.0, 8.0), "hb"), UP + [(10.0, "l"), (6.0, "q")], {}),
        ("link_B_nothing_arrives_3s", lambda: Link((5.0, 8.0), "all"), UP + [(14.0, "q")], {}),
        ("link_C_heartbeats_missing_6s", lambda: Link((5.0, 11.0), "hb"), UP + [(18.0, "q")], {}),
        ("link_D_nothing_arrives_on_the_ground", lambda: Link((2.0, 5.0), "all"), [(0.3, "a"), (0.5, "a"), (6.0, "q")], {}),
        # sim_link2.py
        ("link_E_dead_then_bridge_back", view(back_at=9.0), UP + [(18.0, "q")], {}),
        ("link_F_dead_for_good", view(back_at=None), UP + [(10.0, "^C")], {}),
        ("link_G_dead_b_pressed_bridge_back", view(back_at=8.0), UP + [(5.4, "b"), (6.0, "q"), (2.0, "^C")], {}),
        ("link_H_dead_controller_lands_itself", view(back_at=None, own_fs=True), UP + [(14.0, "^C")], {}),
        ("link_I_dead_on_the_ground_then_flies", view(dead_at=2.0, back_at=5.0), [(8.0, "a"), (0.5, "a"), (0.8, "j"), (6.0, "l"), (8.0, "q")], {}),
        # every other stop of fly(), one case each
        ("stop_tilt_in_the_air", lambda: Events(at=[(6.0, "roll", 36.5)]), UP + [(8.0, "q")], {}),
        ("stop_tilt_near_the_ground", lambda: Events(at=[(1.0, "pitch", -21.0)]), UP + [(4.0, "q")], {}),
        ("tilt_25_in_the_air_is_allowed", lambda: Events(at=[(6.0, "roll", 25.0), (7.0, "roll", 0.0)]), UP + [(7.0, "l"), (6.0, "q")], {}),
        ("land_battery_under_10V", lambda: Events(at=[(6.0, "volt", 9.9)]), UP + [(12.0, "q")], {}),
        ("land_time_limit_in_hold", hold(), UP + [(14.0, "q")], dict(max_time=5.0)),
        ("land_controller_lands_by_itself", lambda: Events(at=[(6.0, "mode", 9)]), UP + [(12.0, "q")], {}),
        ("land_controller_battery_failsafe", lambda: Events(at=[(5.0, "volt", 10.4), (6.0, "mode", 9)]), UP + [(12.0, "q")], {}),
        ("land_height_data_lost", hold(lost=6.0), UP + [(12.0, "q")], {}),
        ("land_over_the_ceiling", lambda: Events(at=[(6.0, "baro", 1.2)]), UP + [(12.0, "q")], {}),
        ("push_down_over_the_ceiling", lambda: Events(at=[(6.0, "baro", 0.9)]), UP + [(8.0, "l"), (8.0, "q")], {}),
        ("land_vibration_over_60", lambda: Events(at=[(6.0, "vib", 75.0)]), UP + [(12.0, "q")], {}),
        ("arming_refused_low_battery", lambda: Events(at=[(0.0, "volt", 10.5)]), [(0.3, "a"), (0.5, "a"), (1.0, "q")], {}),
        ("arming_refused_not_level", lambda: Events(at=[(0.0, "roll", 12.0)]), [(0.3, "a"), (0.5, "a"), (1.0, "q")], {}),
        ("arming_refused_by_the_controller", lambda: Events(never_arm=True), [(0.3, "a"), (0.5, "a"), (4.5, "q")], {}),
        ("link_restarted_after_broken_pipe", lambda: Events(pipe=(6.0, 6.3)), UP + [(8.0, "l"), (6.0, "q")], {}),
        ("trim_and_ceiling_clamp", hold(), UP + [(3.0, "w")] + [(0.3, "w")] * 9 + [(4.0, "l"), (6.0, "q")], dict(trim_roll=2.0, trim_pitch=-1.5, ceil=1.0, jump_height=1.5)),
    ]


HB = lambda mode, armed: frame(0, struct.pack("<IBBBBB", mode, 2, 3, 128 if armed else 0, 4, 3))
TELEMETRY = (
    frame(30, struct.pack("<I6f", 5, 0.1, -0.25, 1.0, 0, 0, 0)) + frame(1, struct.pack("<IIIHHhb", 1, 2, 0x10000003, 500, 11870, 120, 77) + bytes(12))
    + frame(65, struct.pack("<I18HBB", 9, 1500, 1501, 1000, 1499, *([0] * 14), 16, 200)) + frame(33, struct.pack("<IiiiihhhH", 7, 0, 0, 0, 1234, 0, 0, 0, 0))
    + frame(33, struct.pack("<IiiiihhhH", 7, 0, 0, 0, 9999, 0, 0, 0, 0), compid=154)                 # not the autopilot: ignored
    + frame(74, struct.pack("<ffffhH", 0, 0, 0, -0.75, 90, 43)) + frame(241, struct.pack("<Q3f3I", 1, 3.5, 7.25, 5.0, 1, 2, 3))
    + frame(253, bytes([6]) + b"PreArm: Battery 1 low voltage failsafe".ljust(50, b"\0") + bytes(3)) + frame(253, bytes([4]) + b"caf\xe9")
    + b"\x00\x01\xfd garbage \xfd" + frame(77, struct.pack("<HB", 400, 4)) + frame(22, struct.pack("<fHH", 2.5, 900, 7) + mp.name16("PILOT_SPD_UP") + bytes([9]))
    + frame(30, struct.pack("<I6f", 5, 0.1, -0.25, 1.0, 0, 0, 0))[:-1] + b"\x00"                     # wrong checksum: dropped
    + HB(2, True))


def drones():
    arm_stop = [["fc"], ["cmd", 176, 1, 2], ["cmd", 400, 1], ["spin", 0.3], ["stop"], ["spin", 2.5]]
    arm_land = [["fc"], ["cmd", 176, 1, 2], ["cmd", 400, 1], ["spin", 0.2], ["cmd", 176, 1, 9], ["spin", 2.5]]
    return [
        ("connect_udp", [["connect"], ["spin", 1.5]], "auto", {}),
        ("connect_udp_answers_lost", [["connect"], ["spin", 1.5]], "auto", dict(acks=False)),
        ("connect_falls_back_to_tcp", [["connect"], ["spin", 1.5]], "auto", dict(udp_silent=True)),
        ("connect_udp_only_no_heartbeat", [["connect"]], "udp", dict(udp_silent=True)),
        ("connect_tcp", [["connect"], ["spin", 1.0]], "tcp", {}),
        ("arm_then_stop_answers_arrive", arm_stop, "udp", {}),
        ("arm_then_stop_answers_lost", arm_stop, "udp", dict(acks=False)),
        ("arm_then_land_answers_arrive", arm_land, "udp", {}),
        ("arm_then_land_answers_lost", arm_land, "udp", dict(acks=False)),
        ("arm_then_stop_over_tcp", arm_stop, "tcp", {}),
        ("param_answered_on_second_try", [["connect"], ["param", "PILOT_SPD_UP"], ["param", "THR_DZ"], ["param", "RC4_DZ"]], "udp",
         dict(params={"PILOT_SPD_UP": (2.5, 2), "THR_DZ": (100.0, 1)})),
        ("telemetry_decoding", [["connect"], ["spin", 1.0], ["override", 1500, 1500, 1000, 1500], ["spin", 0.2]], "udp", dict(extra=[(0.8, TELEMETRY)])),
        ("override_heartbeat_once_a_second_and_release", [["connect"], ["override", 1500, 1500, 1000, 1500]]
         + sum(([["override", 1520, 1480, 1200 + i, 1510], ["sleep", 0.05]] for i in range(45)), []) + [["release"]], "udp", {}),
        ("silent_link_new_connection_every_3s", [["connect"], ["spin", 0.5]] + sum(([["poll"], ["revive"], ["sleep", 0.05]] for _ in range(200)), []), "udp", dict(silent_after=2.0)),
        ("stop_on_a_broken_connection", [["connect"], ["cmd", 400, 1], ["spin", 1.0], ["sleep", 0.4], ["stop"], ["spin", 1.0]], "udp", dict(broken=(1.5, 3.1))),
    ]


def main():
    os.makedirs(OUT, exist_ok=True)
    for old in os.listdir(OUT):
        if old.endswith(".json.z"): os.remove(os.path.join(OUT, old))
    index = []; total = 0
    for name, make, keys, settings in loops():
        print("recording", name, file=sys.stderr, flush=True)
        rec, d = record_loop(name, make, keys, **settings)
        index.append(rec)
    for name, steps, link, world in drones():
        index.append(record_drone(name, steps, link, **world))
    for rec in index:
        data = json.dumps(rec, ensure_ascii=False, separators=(",", ":")).encode()
        c = zlib.compressobj(9, zlib.DEFLATED, -15); packed = c.compress(data) + c.flush()
        with open(os.path.join(OUT, "%s_%s.json.z" % (rec["kind"], rec["name"])), "wb") as f: f.write(packed)
        total += len(packed)
        r = rec["result"]
        if rec["kind"] == "loop":
            print("loop  %-40s %4d turns, end %-11s forced stops %d, arms %d, modes asked %s\n        notes: %s" % (rec["name"], r["turns"], r["end"], r["forced_stops"], r["arms"], r["modes_asked"], " > ".join(n[:60] for n in r["notes"] if not n.startswith("target"))))
        else:
            print("drone %-40s %4d events, links %d, controller at the end: armed %s, mode %d" % (rec["name"], len(rec["events"]), r["links"], r["controller_armed"], r["controller_mode"]))
    print("%d recordings, %d kB packed, in %s" % (len(index), total // 1024, os.path.relpath(OUT, ROOT)))


if __name__ == "__main__":
    main()
