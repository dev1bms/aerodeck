#!/usr/bin/env python3
"""Keyboard test control for the TETHERED Q450-P1 (experimental, decision B5).

  fly_keys.py --check           no arming: link, RC override path, pre-arm checks
  fly_keys.py --dry             NO PROPELLERS: throttle limited to 15 %
  fly_keys.py [--max 60]        tethered test with propellers
  fly_keys.py --height          no arming: shows the height reading for 20 s (lift the drone by hand to check it)
  --max-time S (default 60): lands by itself after S seconds armed (0 = off)
  fly_keys.py --hold [--ceil 1.2]   HEIGHT HOLD: the controller's own ALT_HOLD mode (barometer, no GPS) holds a target
                                height; this program never asks for more than the ceiling, pushes down 0.2 m above it
                                and lands 0.5 m above it. In --hold the keys change: the first j or w takes off to
                                --jump-height (0.6 m), then w / s = target +0.1 / -0.1 m (under 0.3 m = land),
                                l = the controller's LAND mode; motors are cut at touchdown (vibration spike or tilt).
                                Flown tethered on 2026-12-08 on an uncharged pack: it held about 0.5 m for 10 s, then
                                tipped over at touchdown; the touchdown cut and the direct take-off were added after
                                that and are NOT TESTED WITH MOTORS. Barometer height wanders by +-0.3 m: keep the tether.
  options: --trim-pitch DEG (+ = back), --trim-roll DEG (+ = right): constant lean against a steady drift
  fly_keys.py --hold --payload  PAYLOAD TEST (Belal, 2026-12-10): the two stops that act on motor power are OFF: the cut of
                                a take-off that has not lifted at --lift-max, and the landing when the motor output stays
                                over --max for 1 s. A load that is too heavy then keeps the motors at full power until
                                l or b is pressed. Every other stop stays. Over 70 % the status line warns; nothing more.

Keys (Latin or Arabic layout, same physical key):
  a        arm (motors start turning slowly)
  j        jump: throttle ramps to --jump (default 50 %) in about one second, then use w / s
  w / s    throttle up 1 % / down 2 %
  arrows   tilt forward, back, left, right by --tilt degrees (default 6, max 12): a tap lasts --tap seconds (0.3),
           holding the key keeps the tilt and it ends 0.2 s after release. Nothing brakes the drone: tap the other way.
  z / x    rotate left / right (nose turns) at --yaw-rate degrees per second (default 30, max 90): a tap lasts --tap
           seconds, holding the key keeps turning. The arrows always move relative to the nose.
  l        land: throttle ramps down, then disarm
  q        quit (only when disarmed)
  h        show the key list again
  b        STOP: motors off at once (forced disarm), the drone drops. The ONLY key that does this (Belal, 2026-12-09:
           a wrong key cut the motors at 1 m). Every other key, space included, does nothing. Ctrl-C also stops.

The key list for the chosen mode (English + Arabic, with the real numbers) stays on the last lines of the terminal
window while the program runs; --no-pin prints it once instead. Without --host the bridge is found by
find_drone.py (last address, the name dronebridge.local, then a scan of the Mac's network).

Flight mode Stabilize, control by RC_CHANNELS_OVERRIDE at 20 Hz through DroneBridge, via the system `nc`:
UDP 14550 from this Mac's fixed port 14560 (Belal, 2026-12-10: a lost Wi-Fi packet is then simply missing, while over
TCP every loss held the whole stream back until it was sent again); TCP 5760 if nothing comes over UDP within 3 s, or
always with --link tcp. The link in use is printed at the start and written in the first note of the log.
Cuts the motors by itself: tilt over the limit. Lands by itself: lost link (nothing heard from the controller for 2 s, or
no heartbeat for 5 s), battery under 10.0 V, --max-time. Until 2026-12-10 a heartbeat gap of 2 s CUT the motors: it did so
twice in flight at 0.6 m, once while other telemetry was still arriving (Belal's decision B19: land instead). With the link
really down nothing sent from here arrives: the controller then runs its own failsafe after RC_OVERRIDE_TIME (below).
Without --hold, height and vibration are only SHOWN and LOGGED and nothing limits height. Nothing limits sideways drift
in any mode (no position sensor): the tether does. --hold also lands on: height data lost, motor output over --max for 1 s
(pulling on the tether), vibration over 60 for 1 s, or the controller switching to LAND by itself (its failsafes).
A throttle-based height ceiling was tried on 2026-12-08 and removed: in simulation it overshot 1 m to 2 m and landed hard.
If this program dies, the controller sees no overrides for RC_OVERRIDE_TIME (1.5 s) and runs its radio failsafe.
"""
import argparse, json, os, select, struct, subprocess, sys, termios, time, tty, math

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "bridge", "tools"))
import mav_params as mp
import find_drone

mp.EXTRA.update({1: 124, 30: 39, 33: 104, 65: 118, 70: 124, 74: 20, 76: 152, 77: 143, 241: 90, 253: 83})
IGN = 65535
ARM_KEYS, UP_KEYS, DOWN_KEYS, LAND_KEYS, QUIT_KEYS, JUMP_KEYS = "aAش", "wWص", "sSس", "lLم", "qQض", "jJت"
YAW_L_KEYS, YAW_R_KEYS = "zZ\u0626", "xX\u0621"
HELP_KEYS = "hH?\u0627"
STOP_KEYS = "bB\ufefb"              # the b key; on the Arabic layout it types lam + alef (handled where keys are read)


UDP_PORT, UDP_LOCAL = 14550, 14560    # the bridge's MAVLink UDP port; this program's own fixed port (one entry on the bridge)


class QuietLink(mp.Link):
    """TCP link; nc's own error lines ("Host is down") stay off the screen."""
    name = "TCP 5760"
    def __init__(self, host, port=5760):
        import fcntl, os, subprocess
        self.p = subprocess.Popen(["nc", host, str(port)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0, start_new_session=True)
        fd = self.p.stdout.fileno(); fcntl.fcntl(fd, fcntl.F_SETFL, fcntl.fcntl(fd, fcntl.F_GETFL) | os.O_NONBLOCK)
        self.buf = b""; self.seq = 0


class UdpLink(mp.Link):
    """UDP link through `nc -u`. DroneBridge adds a sender to its UDP clients by itself (read on the real bridge,
    2026-12-10: data back 0.05 s after the first heartbeat) and keeps the entry after the program ends; the fixed local
    port makes every new attempt reuse that one entry. Nothing arrives until something is sent: see Drone.keepalive."""
    name = "UDP 14550"
    def __init__(self, host, port=UDP_PORT):
        import fcntl
        self.p = subprocess.Popen(["nc", "-u", "-p", str(UDP_LOCAL), host, str(port)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, bufsize=0, start_new_session=True)
        fd = self.p.stdout.fileno(); fcntl.fcntl(fd, fcntl.F_SETFL, fcntl.fcntl(fd, fcntl.F_GETFL) | os.O_NONBLOCK)
        self.buf = b""; self.seq = 0


class Drone:
    def __init__(self, host, link="auto"):
        self.host = host; self.udp = link != "tcp"; self.fallback = link == "auto"; self.web = host   # web = the bridge's web server
        self.l = self.new_link(); self.fc = None
        self.armed = False; self.mode = None; self.roll = self.pitch = 0.0; self.volt = None
        self.rc = None; self.health = None; self.hb_t = 0.0; self.texts = []; self.acks = []
        self.pending = {}                        # UDP: commands sent and not yet answered: (command, params) -> [time sent, times sent]
        self.rx_t = 0.0                          # time of the last message of any kind from the controller
        self.t_rec = 0.0; self.n_rec = 0         # last new connection attempt, and how many
        self.t_gcs = 0.0; self.alt = None; self.climb = 0.0; self.vib = None; self.clip = 0; self.alt_t = 0.0; self.out = None

    def new_link(self):
        return UdpLink(self.host) if self.udp else QuietLink(self.host)

    def keepalive(self):
        """Over UDP the bridge only sends to a program that sends: a ground-station heartbeat at least once a second
        (the same one override() sends). A send that fails is left to revive(): no data for 2 s = new attempt."""
        if self.udp and time.time() - self.t_gcs > 1:
            try: self.l.send(0, struct.pack("<IBBBBB", 0, 6, 8, 0, 4, 3))
            except (BrokenPipeError, OSError): pass
            self.t_gcs = time.time()

    def poll(self):
        self.keepalive()
        for s, c, m, p in self.l.recv(0):
            self.rx_t = time.time()
            if m == 0 and c == 1:
                q = p + bytes(9 - len(p)); self.fc = (s, c); self.hb_t = time.time()
                self.mode = struct.unpack_from("<I", q, 0)[0]; self.armed = bool(q[6] & 128)
            elif m == 30:
                q = p + bytes(28 - len(p)); self.roll = math.degrees(struct.unpack_from("<f", q, 4)[0]); self.pitch = math.degrees(struct.unpack_from("<f", q, 8)[0])
            elif m == 1:
                q = p + bytes(31 - len(p)); self.health = struct.unpack_from("<I", q, 8)[0]; self.volt = struct.unpack_from("<H", q, 14)[0] / 1000
            elif m == 65:
                q = p + bytes(42 - len(p)); self.rc = struct.unpack_from("<4H", q, 4)
            elif m == 33 and c == 1:      # height above the start point; VFR_HUD alt stays at 0.00 on this aircraft (no GPS fix)
                q = p + bytes(28 - len(p)); self.alt = struct.unpack_from("<i", q, 16)[0] / 1000.0; self.alt_t = time.time()
            elif m == 74 and c == 1:      # climb rate only: the vz of message 33 reads 0 here
                q = p + bytes(20 - len(p)); self.climb = struct.unpack_from("<f", q, 12)[0]; self.out = struct.unpack_from("<H", q, 18)[0]
            elif m == 241 and c == 1:
                q = p + bytes(32 - len(p)); self.vib = max(struct.unpack_from("<3f", q, 8)); self.clip = sum(struct.unpack_from("<3I", q, 20))
            elif m == 253:
                self.texts.append(p[1:].split(b"\0")[0].decode("ascii", "replace"))
            elif m == 77:
                q = p + b"\0\0\0"; self.acks.append((struct.unpack_from("<H", q, 0)[0], q[2]))
                for key in [k for k in self.pending if k[0] == self.acks[-1][0]]: del self.pending[key]
        self.resend()

    def param(self, name):
        for _ in range(4):
            self.l.send(20, struct.pack("<hBB", -1, *self.fc) + mp.name16(name)); t = time.time()
            while time.time() - t < 1.5:
                for s, c, m, p in self.l.recv(0.1):
                    if m == 22 and mp.pv(p)[0] == name: return mp.pv(p)[1]
        return None

    SURE = (176, 400)      # mode change, arm / disarm: over UDP sent again until the controller answers (accepted or refused)

    def cmd(self, command, *a):
        a = list(a) + [0] * (7 - len(a))
        self.send_cmd(command, a)
        if self.udp and command in self.SURE:
            for key in [k for k in self.pending if k[0] == command]: del self.pending[key]      # the newest command of a kind wins: an arm
            self.pending[(command,) + tuple(a)] = [time.time(), 1]                               # still waiting must never be sent again after a stop

    def send_cmd(self, command, a):
        try: self.l.send(76, struct.pack("<7fHBBB", *a, command, self.fc[0], self.fc[1], 0))
        except (BrokenPipeError, OSError): self.revive(force=True)       # a dead connection must not end the program in the middle of a landing

    def resend(self):
        """A lost UDP datagram loses the command in it. No COMMAND_ACK within 0.5 s = send it again, at most twice more;
        an answer of any kind (also a refusal) ends it, so a refused arming is never retried."""
        now = time.time()
        for key, (t, n) in list(self.pending.items()):
            if now - t < 0.5: continue
            if n >= 3: del self.pending[key]; continue
            self.pending[key] = [now, n + 1]; self.send_cmd(key[0], list(key[1:]))

    def override(self, roll, pitch, thr, yaw):
        self.l.send(70, struct.pack("<8HBB", roll, pitch, thr, yaw, IGN, IGN, IGN, IGN, self.fc[0], self.fc[1]))
        if time.time() - self.t_gcs > 1:
            self.l.send(0, struct.pack("<IBBBBB", 0, 6, 8, 0, 4, 3)); self.t_gcs = time.time()

    def release(self):
        for _ in range(3):
            self.l.send(70, struct.pack("<8HBB", 0, 0, 0, 0, IGN, IGN, IGN, IGN, self.fc[0], self.fc[1])); time.sleep(0.05)

    def connect(self):
        t = time.time()
        while time.time() - t < 10 and not self.fc:
            self.poll(); time.sleep(0.05)
            if self.udp and self.fallback and not self.fc and time.time() - t > 3:
                print("nothing over UDP in 3 s: using TCP 5760")
                self.close_link(); self.udp = False; self.l = self.new_link()
        if not self.fc: sys.exit("no heartbeat from the flight controller: is the battery on and the Mac on the same Wi-Fi?")
        print("link: %s" % self.l.name)
        for mid, us in ((30, 50000), (1, 500000), (65, 200000), (33, 100000), (74, 100000), (241, 50000)):
            for _ in range(3 if self.udp else 1):     # over UDP each request waits for its own answer (up to 3 tries)
                n = len(self.acks); self.cmd(511, mid, us); t = time.time()
                while self.udp and time.time() - t < 0.4 and not any(c == 511 for c, _ in self.acks[n:]):
                    self.poll(); time.sleep(0.02)
                if any(c == 511 for c, _ in self.acks[n:]): break

    def close_link(self):
        try: self.l.close(); self.l.p.wait(timeout=0.2)     # waited for: a new UDP attempt binds the same local port
        except Exception: pass

    def reconnect(self):
        self.close_link(); self.l = self.new_link(); self.n_rec += 1

    def forget_udp(self):
        """On exit: take this program off the bridge's UDP list, or the bridge keeps sending about 3 kB/s to a closed
        port. DroneBridge can only clear its whole list (and never answers that request), so it is cleared only when
        every entry is this program's own address and port: the app may be on the list too."""
        if not self.udp: return
        try:
            def run(cmd): return subprocess.run(cmd, capture_output=True, text=True, timeout=4).stdout
            iface = [x.split()[-1] for x in run(["route", "-n", "get", self.host]).splitlines() if "interface:" in x]
            import re
            me = "%s:%d" % (re.search(r"inet (\d+\.\d+\.\d+\.\d+)", run(["ifconfig", iface[0]])).group(1), UDP_LOCAL)
            clients = json.loads(run(["curl", "-s", "-m", "2", "http://%s/api/system/stats" % self.web])).get("udp_clients") or []
            if clients and all(c == me for c in clients):
                run(["curl", "-s", "-m", "1", "-X", "DELETE", "http://%s/api/settings/clients/clear_udp" % self.web])
        except Exception:
            pass

    def revive(self, force=False, every=None):
        """New connection when the old one is silent for 2 s (at most every 3 s) or broken (force: at most every second).
        2026-12-10: a silent connection never came back by itself, for up to 120 s, so no command could arrive."""
        now = time.time()
        if (force or now - max(self.rx_t, self.hb_t) > 2) and now - self.t_rec > (every or (1.0 if force else 3.0)):
            self.t_rec = now; self.reconnect(); return True
        return False

    def stop(self):
        """Motors off now: zero throttle + forced disarm, repeated until the controller reports disarmed."""
        t = time.time()
        while time.time() - t < 3:
            self.revive(every=1.0)
            try: self.override(1500, 1500, 1000, 1500); self.cmd(400, 0, 21196)
            except (BrokenPipeError, OSError): self.revive(force=True)
            time.sleep(0.05); self.poll()
            if not self.armed and time.time() - t > 0.3: break


def check(d):
    print("battery %.2f V   roll %+.1f  pitch %+.1f deg   armed: %s" % (d.volt or 0, d.roll, d.pitch, d.armed))
    if d.armed: sys.exit("controller is ARMED: not touching it")
    d.cmd(176, 1, 0)
    ok = True
    for want in ((1500, 1500, 1000, 1500), (1600, 1450, 1000, 1500)):
        t = time.time()
        while time.time() - t < 1.5:
            d.override(*want); time.sleep(0.05); d.poll()
        good = d.rc is not None and all(abs(a - b) <= 2 for a, b in zip(d.rc, want)); ok &= good
        print("override sent %s  controller reads %s  %s" % (want, d.rc, "OK" if good else "MISMATCH"))
    d.texts.clear(); d.cmd(401); t = time.time()
    while time.time() - t < 4:
        d.override(1500, 1500, 1000, 1500); time.sleep(0.05); d.poll()
    for x in dict.fromkeys(d.texts): print("  controller:", x)
    pre = bool(d.health is not None and d.health & 0x10000000)
    print("mode %s (0 = Stabilize)   pre-arm checks: %s" % (d.mode, "PASS" if pre else "FAIL"))
    d.release()
    print("RESULT:", "ready" if ok and pre and d.mode == 0 else "NOT ready")


def height(d):
    """No arming: print the height reading relative to the start, so it can be checked by lifting the drone by hand."""
    if d.armed: sys.exit("controller is ARMED: not touching it")
    t = time.time(); ref = None; last = 0.0
    print("height reading for 20 s (0 = where it stands now). Lift the drone by hand: the number must follow.")
    while time.time() - t < 20:
        d.poll(); time.sleep(0.05)
        if d.alt is not None and ref is None: ref = d.alt
        if ref is not None and time.time() - last >= 0.5:
            print("  height %+5.2f m   climb %+5.2f m/s" % (d.alt - ref, d.climb)); last = time.time()
    if ref is None: print("RESULT: no height data from the controller")


def term_size():
    """(columns, lines) of the terminal window, or None when the output is not a terminal."""
    try: return os.get_terminal_size(sys.stdout.fileno())
    except (OSError, ValueError, AttributeError): return None


def key_lines(a, hold, max_thr, tmax):
    """The key list for this run: keys, English, Arabic, with the numbers of this run. Every line fits 80 columns;
    every Arabic text starts and ends with an Arabic letter, so a terminal that reorders right-to-left text keeps
    the numbers and signs in place."""
    rows = [("a", "arm (motors turn slowly)", "تشغيل المحركات")]
    if hold:
        jh = min(tmax, a.jump_height)
        rows += [("j", "take off to %.1f m" % jh, "إقلاع إلى %.1f م" % jh),
                 ("w / s", "up / down 0.1 m (max %.1f m)" % tmax, "أعلى / أسفل 10 سم، الحد %.1f م" % tmax)]
    else:
        jt = min(max_thr, a.jump)
        rows += [("j", "jump: throttle to %.0f %%" % jt, "قفزة: الدفع إلى %.0f بالمئة" % jt),
                 ("w / s", "throttle +1 %% / -2 %% (max %.0f %%)" % max_thr, "زيادة / تقليل الدفع")]
    rows += [("arrows", "forward / back / left / right", "أمام / خلف / يسار / يمين"),
             ("z / x", "turn left / right", "دوران يسار / يمين"),
             ("l", "land", "هبوط"),
             ("b", "STOP NOW: motors off, it DROPS", "إيقاف فوري: الطائرة تسقط"),
             ("q", "quit (only when disarmed)", "خروج والمحركات مطفأة"),
             ("h", "show this list again", "إظهار القائمة")]
    return ["---- KEYS " + "-" * 34 + " Ctrl-C also stops the motors"] + ["  %-7s %-36s  %s" % r for r in rows]


class Legend:
    """The key list on the last lines of the terminal window: a scroll region keeps the status line and the
    messages above it, so nothing is lost from the scroll-back. Falls back to a plain print when the output is
    not a terminal, the window is too low, or pin is off."""
    def __init__(s, lines, pin=True):
        s.lines = lines; s.pin = pin; s.size = None            # size = terminal size while pinned

    def _draw(s):
        w = sys.stdout.write; top = s.size.lines - len(s.lines)
        w("\0337\033[1;%dr" % top)                               # save the cursor; scroll region = all but the last lines
        for i, x in enumerate(s.lines): w("\033[%d;1H\033[K%s" % (top + 1 + i, x[:s.size.columns - 1]))
        w("\0338"); sys.stdout.flush()

    def show(s):
        sz = term_size() if s.pin else None
        if not sz or sz.lines < len(s.lines) + 8 or sz.columns < 40:
            s.size = None; sys.stdout.write("\r\033[K" + "\n".join(s.lines) + "\n"); sys.stdout.flush(); return
        if s.size != sz:                                        # first time, or the window was resized: make room below the cursor
            n = len(s.lines); sys.stdout.write("\r\033[K" + "\n" * n + "\033[%dA" % n)
        s.size = sz; s._draw()

    def check(s):
        if s.size and term_size() != s.size: s.show()

    def hide(s):
        if not s.size: return
        w = sys.stdout.write; top = s.size.lines - len(s.lines)
        w("\0337\033[r")                                        # scroll region off
        for i in range(len(s.lines)): w("\033[%d;1H\033[K" % (top + 1 + i))
        w("\0338"); sys.stdout.flush(); s.size = None


def fly(d, a):
    max_thr = 15.0 if a.dry else a.max
    min_volt = 10.8 if a.dry else a.min_volt
    hold = a.hold; fm = 2 if hold else 0          # flight mode: 2 = ALT_HOLD, 0 = Stabilize, 9 = LAND
    payload = getattr(a, "payload", False)        # payload test: no automatic stop on motor power (Belal's decision B18)
    if payload and not hold: sys.exit("--payload goes with --hold (in Stabilize nothing stops on motor power: the throttle limit is --max)")
    y_full = d.param("PILOT_Y_RATE") or 202.5; y_dz = d.param("RC4_DZ"); y_dz = 20.0 if y_dz is None else y_dz
    def yoff(rate):
        """Yaw stick offset in PWM for a turn rate in deg/s: dead zone RC4_DZ, then linear to PILOT_Y_RATE at full stick."""
        return 0 if abs(rate) < 0.5 else int(math.copysign(y_dz + min(1.0, abs(rate) / y_full) * (500 - y_dz), rate))
    if hold:
        if a.dry: sys.exit("--hold cannot be used with --dry: without propellers the controller would run the motors up")
        spd_up, spd_dn, dz = d.param("PILOT_SPD_UP"), d.param("PILOT_SPD_DN"), d.param("THR_DZ")
        if not spd_up or spd_dn is None or dz is None: sys.exit("could not read PILOT_SPD_UP / PILOT_SPD_DN / THR_DZ from the controller")
        if spd_up > 20: spd_up /= 100.0; spd_dn /= 100.0          # older firmware: cm/s
        if spd_dn <= 0: spd_dn = spd_up
        tmax = a.ceil
        def rate_pwm(v):
            """Throttle stick for a climb rate in m/s: dead zone THR_DZ around the middle, then linear to PILOT_SPD_UP / _DN."""
            if v > 0: x = 1500 + dz + v / spd_up * (500 - dz)
            elif v < 0: x = 1500 - dz + v / spd_dn * (500 - dz)
            else: x = 1500
            return int(max(1000, min(2000, x)))
    def off(deg):
        """Stick offset in PWM for a lean angle: 20 PWM dead zone, then 480 PWM = 30 degrees (ATC_ANGLE_MAX)."""
        return 0 if abs(deg) < 0.05 else int(math.copysign(20 + abs(deg) / 30.0 * 480, deg))
    print("%s   throttle limit %.0f %%   battery %.2f V" % ("DRY RUN - NO PROPELLERS" if a.dry else "TETHERED TEST WITH PROPELLERS", max_thr, d.volt or 0))
    if hold: print("HEIGHT HOLD (controller mode ALT_HOLD): take-off to %.1f m with j or w, then w / s = +-0.1 m up to %.1f m. Battery %.2f V%s" % (min(tmax, a.jump_height), tmax, d.volt or 0, "" if (d.volt or 0) >= 11.4 else ": LOW, the controller lands by itself 10 s after it drops under 10.5 V"))
    kl = key_lines(a, hold, max_thr, tmax if hold else 0.0)
    if payload:
        print("PAYLOAD TEST: no automatic stop on motor power (the no-lift cut and the landing above %.0f %% are OFF). A load that is too heavy keeps the motors at full power until you press l (land) or b (stop). Still active: tilt, lost link, battery, lost height data, ceiling, vibration, time limit." % max_thr)
        kl[0] = "---- KEYS ---- PAYLOAD TEST: power stops OFF, only l / b / Ctrl-C stop it"
    leg = Legend(kl, pin=not getattr(a, "no_pin", False)); leg.show()
    fd = sys.stdin.fileno(); old = termios.tcgetattr(fd); tty.setcbreak(fd)
    os.makedirs(os.path.join(os.path.dirname(os.path.abspath(__file__)), "logs"), exist_ok=True)
    log = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "logs", time.strftime("%Y-%m-%d_%H%M%S") + ("_dry" if a.dry else "") + ".csv"), "w")
    log.write("t,armed,thr_pct,roll_deg,pitch_deg,volt,cmd_roll,cmd_pitch,height_m,climb_ms,vib_max_ms2,clip_total,mode,target_m,thr_pwm,cmd_yaw,note\n"); t0 = time.time()
    thr = 0.0; nudge = (0, 0, 0.0); landing = False; note = "press a to arm (link %s)" % getattr(getattr(d, "l", None), "name", "?"); t_up = 0.0; t_line = 0.0; was_armed = False; t_arm = 0.0; ramp_to = None; t_prev = time.time()
    alt0 = None; t_armed = 0.0
    tgt = 0.0; took_off = False; t_out = t_vib = time.time(); t_lcmd = t_land = t_still = t_dis = 0.0
    lift_seen = False; t_low = 0.0           # K42 (D83): seen in the air (median height >= 0.3 m for 0.5 s) since arming
    up_peak = 0.0; t_hit = -9.0; clip_was = 0  # D86: fastest climb since arming (EKF); last impact or fall; clipping seen
    t_desc = -9.0; t_move = 0.0               # D89: last time it went down faster than 0.3 m/s; last time it moved up or down (0.2 m/s)
    t_arrow = 0.0; yaw = (0, 0.0); t_yawk = 0.0
    hs = []; t_hs = 0.0; hf = None            # hf = median of the last 5 height readings: the barometer jumps at lift-off
    def say(x):
        sys.stdout.write("\r\033[K" + x + "\n"); sys.stdout.flush()
    try:
        d.cmd(176, 1, fm)
        while True:
            r, _, _ = select.select([fd], [], [], 0.05)
            keys = os.read(fd, 64).decode("utf-8", "ignore") if r else ""
            i = 0
            while i < len(keys):
                k = keys[i]; i += 1
                arrow = None
                if k == "\x1b":                      # swallow the whole escape sequence: its letters are not keys
                    if keys[i:i + 1] in ("[", "O") and keys[i:i + 1]:
                        j = i + 1
                        while j < len(keys) and not ("@" <= keys[j] <= "~"): j += 1
                        seq = keys[i + 1:j + 1]; i = j + 1
                        if seq in ("A", "B", "C", "D"): arrow = seq
                    if not arrow: continue
                if arrow:
                    if d.armed and not landing:
                        dirv = {"A": (0, -1), "B": (0, 1), "C": (1, 0), "D": (-1, 0)}[arrow]; nowk = time.time()
                        fresh = dirv != nudge[:2] or nowk - t_arrow > 0.25        # a new press, not the key repeating
                        nudge = dirv + (max(nudge[2] if not fresh else 0.0, nowk + (a.tap if fresh else 0.2)),); t_arrow = nowk
                elif k in YAW_L_KEYS or k in YAW_R_KEYS:
                    if d.armed and not landing:
                        yd = -1 if k in YAW_L_KEYS else 1; nowk = time.time()
                        fresh = yd != yaw[0] or nowk - t_yawk > 0.25
                        yaw = (yd, max(yaw[1] if not fresh else 0.0, nowk + (a.tap if fresh else 0.2))); t_yawk = nowk
                elif k in ARM_KEYS:
                    if d.armed: pass
                    elif (d.volt or 0) < min_volt: note = "battery %.2f V is under %.1f V: charge it" % (d.volt or 0, min_volt)
                    elif abs(d.roll) > 10 or abs(d.pitch) > 10: note = "not level: not arming"
                    elif hold and d.mode != 2:
                        d.cmd(176, 1, 2); note = "controller was not in ALT_HOLD: asked for it, press a again"
                    else:
                        thr = 0.0; tgt = 0.0; took_off = False; landing = False; d.texts.clear(); d.cmd(176, 1, fm); d.cmd(400, 1); t_arm = time.time(); note = "arming..."
                elif k in UP_KEYS:
                    if d.armed and not landing and time.time() - t_up > 0.15:
                        if hold: tgt = min(tmax, a.jump_height if tgt <= 0 else tgt + 0.1); note = "target %.1f m" % tgt   # no slow take-off
                        else: thr = min(max_thr, thr + 1)
                        t_up = time.time()
                elif k in JUMP_KEYS:
                    if d.armed and not landing and hold: tgt = min(tmax, a.jump_height); note = "target %.1f m" % tgt
                    elif d.armed and not landing: ramp_to = min(max_thr, a.jump); note = "jump to %.0f %%" % ramp_to
                elif k in DOWN_KEYS:
                    thr = max(0.0, thr - 2); ramp_to = None
                    if hold and d.armed and not landing:
                        tgt = max(0.0, tgt - 0.1); note = "target %.1f m" % tgt
                        if took_off and tgt < 0.3: landing = True; note = "landing"
                elif k in LAND_KEYS:
                    if d.armed: landing = True; ramp_to = None; note = "landing"
                elif k in QUIT_KEYS and not d.armed:
                    return
                elif k in STOP_KEYS or (k == "\u0644" and keys[i:i + 1] == "\u0627"):
                    if k == "\u0644": i += 1
                    thr = 0.0; tgt = 0.0; landing = False; ramp_to = None; d.stop(); note = "STOP key: motors off"
                elif k in HELP_KEYS:
                    leg.show()                       # screen only: nothing is sent to the drone
                # any other key: ignored
            d.poll()
            if not d.armed and getattr(d, "revive", lambda: False)(): note = "no data from the drone: new connection attempt %d" % d.n_rec
            for x in d.texts: say("controller: " + x)
            d.texts.clear()
            now = time.time()
            fresh = d.alt is not None and now - d.alt_t < 1.0
            if d.armed and not was_armed: alt0 = d.alt; t_armed = now
            if hold and d.armed and not took_off and fresh: alt0 = d.alt      # the controller may re-zero its height when it arms
            if hold and d.armed and tgt > 0 and not landing: took_off = True
            h = d.alt - alt0 if (d.alt is not None and alt0 is not None) else None
            flying = hold and d.armed and took_off
            if fresh and h is not None and d.alt_t != t_hs: hs.append(h); t_hs = d.alt_t; del hs[:-5]
            hf = sorted(hs)[len(hs) // 2] if hs and fresh and h is not None else None
            # D86: in the air needs a real climb too (B32: on the floor the EKF climb drifted to 0.12 m/s, the lift-off
            # reached 0.50; F4: the barometer read +0.52 m with the aircraft standing) and motors under the no-lift limit.
            if flying: up_peak = max(up_peak, d.climb)
            if not flying or hf is None or hf < 0.3 or up_peak < 0.25 or (d.out or 0) > a.lift_max: t_low = now
            elif now - t_low >= 0.5: lift_seen = True
            # D86: a hit or a fall (vibration over the touchdown level, new clipping, falling faster than 1 m/s) and then low:
            # back on the floor, so the no-lift cut works again (K42 had kept it off after any lift).
            if flying and ((d.vib or 0) > a.touch_vib or d.clip > clip_was or d.climb < -1.0): t_hit = now
            clip_was = d.clip
            # D89: a height reading or a tilt alone is no proof of the floor. Contact needs a downward movement (a descent
            # or a fall) that has just stopped, and with it an impact or a landing under way; the height comes on top.
            if flying and d.climb < -0.3: t_desc = now
            if not flying or abs(d.climb) >= 0.2: t_move = now
            ended = now - t_desc < 2.0 and abs(d.climb) < 0.15
            if lift_seen and hf is not None and hf < 0.3 and now - t_hit < 2.0 and ended: lift_seen = False
            floor = not took_off or (ended and (landing or now - t_hit < 2.0))
            tilt_lim = 20.0 if hold and floor else a.max_tilt   # on the floor a tilt is a tip-over; in the air 35 deg is lost control
            if not flying or (d.out or 0) <= max_thr: t_out = now
            if not flying or (d.vib or 0) <= 60: t_vib = now
            if d.armed:
                if not was_armed: note = "ARMED"
                if max(abs(d.roll), abs(d.pitch)) > tilt_lim:
                    tilt = max(abs(d.roll), abs(d.pitch)); thr = 0.0; ramp_to = None; d.stop(); note = "STOP: tilt %.0f deg (limit %.0f)" % (tilt, tilt_lim)   # K47: the angle that tripped it
                elif now - max(d.hb_t, getattr(d, "rx_t", 0.0)) > 2 or now - d.hb_t > 5:
                    # Lost link: land, never cut (B19). If nothing arrives there either, the controller lands by its own failsafe.
                    if not landing:
                        landing = True; ramp_to = None
                        note = "link lost (%s): landing, motors NOT cut" % ("nothing heard for 2 s" if now - max(d.hb_t, getattr(d, "rx_t", 0.0)) > 2 else "no heartbeat for 5 s")
                    if getattr(d, "revive", lambda: False)(): note = "link lost: landing, motors NOT cut - new connection attempt %d" % d.n_rec
                elif (d.volt or 99) < 10.0 and not landing:
                    landing = True; ramp_to = None; note = "battery under 10.0 V: landing"
                elif a.max_time > 0 and now - t_armed > a.max_time and not landing:
                    landing = True; ramp_to = None; note = "time limit %.0f s: landing" % a.max_time
                elif hold and d.mode == 9 and not landing:
                    landing = True; note = "controller is landing by itself" + (": battery under 10.5 V for 10 s" if (d.volt or 99) < 10.6 else " (one of its failsafes)")
                elif flying and not landing and not payload and not lift_seen and (hf is None or hf < 0.3) and (d.out or 0) > a.lift_max and now - t_move >= 0.5:   # D89: and not moving for 0.5 s
                    out = d.out; thr = 0.0; tgt = 0.0; d.stop(); note = "STOP: no lift at %d %% motor command (normal lift-off is about 40 %%): motors off" % out
                elif flying and not landing:
                    if not fresh or hf is None: landing = True; note = "height data lost: landing"
                    elif hf > a.ceil + 0.5: landing = True; note = "%.1f m, 0.5 m over the ceiling: landing" % hf
                    elif not payload and now - t_out > 1.0: landing = True; note = "motor output %d %% over the limit for 1 s: landing" % (d.out or 0)
                    elif now - t_vib > 1.0: landing = True; note = "vibration over 60 for 1 s: landing"
                    elif payload and (d.out or 0) >= 70: note = "MOTORS %d %%: little reserve left - l lands, b stops" % d.out   # screen only
                    elif payload and note.startswith("MOTORS "): note = "target %.1f m" % tgt
            elif was_armed:
                thr = 0.0; tgt = 0.0; took_off = False; landing = False; lift_seen = False; up_peak = 0.0; t_hit = -9.0; t_desc = -9.0
                if "STOP" not in note: note = "disarmed"
            elif note == "arming..." and now - t_arm > 3:
                note = "arming refused (see the controller lines above)"
            was_armed = d.armed
            if landing and not hold:
                thr = max(0.0, thr - 15 * 0.05)
                if thr <= 0 and d.armed: d.cmd(400, 0)
            if not d.armed or landing: ramp_to = None
            if ramp_to is not None:               # jump key: reach the target in about one second, not in one step
                thr = min(ramp_to, thr + a.jump * min(0.2, now - t_prev))
                if thr >= ramp_to: ramp_to = None
            t_prev = now
            if not d.armed: thr = 0.0
            rx, py, until = nudge
            if now > until or not d.armed: rx = py = 0
            tr, tp = (a.trim_roll, a.trim_pitch) if d.armed and (thr > 0 or (hold and took_off)) else (0.0, 0.0)   # arming needs neutral sticks
            pwm = int(1000 + thr * 10)
            yd = yaw[0] if (now <= yaw[1] and d.armed and not landing and (thr > 0 or (hold and took_off))) else 0   # never on the ground: a yaw stick there is the arm / disarm gesture
            if hold:
                if not landing: t_land = 0.0
                if not d.armed or not (took_off or landing):
                    pwm = 1000                                   # on the ground: stick at the bottom
                elif landing:
                    if d.mode != 9 and now - t_lcmd > 1.0: d.cmd(176, 1, 9); t_lcmd = now      # LAND: 0.5 m/s down, disarms by itself
                    if not t_land: t_land = t_still = now
                    if abs(d.climb) > 0.15: t_still = now
                    down = now - t_still > 2.0 and (hf is None or hf < 0.3 or now - t_land > 10)
                    pwm = 1000 if down else rate_pwm(-0.4)       # if LAND was refused, ALT_HOLD still comes down at 0.4 m/s
                    if down and now - t_dis > 1.0: d.cmd(400, 0); t_dis = now                 # not forced: refused unless landed
                    if now - t_land > 0.7 and (d.vib or 0) > a.touch_vib and ended and (hf is None or hf < 0.5 or now - t_land > 4):   # D89: the descent has stopped
                        pwm = 1000; d.stop(); note = "STOP: touchdown (vibration %.0f): motors off" % (d.vib or 0)   # 2026-12-08: it tipped over 0.3 s after the bump
                else:
                    v = max(-0.4, min(a.climb, a.gain * (tgt - hf))) if hf is not None else 0.0
                    if hf is not None and abs(tgt - hf) < 0.08: v = 0.0      # close enough: stick in the middle, the controller holds
                    if hf is not None and hf > a.ceil + 0.2: v = min(v, -0.3); note = "0.2 m over the ceiling: pushing down"
                    elif note.startswith("0.2 m over"): note = "target %.1f m" % tgt
                    pwm = rate_pwm(v)
            try:
                d.override(1500 + off(rx * a.tilt + tr), 1500 + off(py * a.tilt + tp), pwm, 1500 + yoff(yd * a.yaw_rate))
            except (BrokenPipeError, OSError):
                if d.revive(force=True) and not landing: note = "link restarted"
            log.write("%.2f,%d,%.1f,%.1f,%.1f,%.2f,%d,%d,%s,%.2f,%s,%d,%s,%.1f,%d,%d,%s\n" % (now - t0, d.armed, (d.out or 0) if hold else thr, d.roll, d.pitch, d.volt or 0, rx, py, "" if h is None else "%.2f" % h, d.climb, "" if d.vib is None else "%.1f" % d.vib, d.clip, d.mode, tgt, pwm, yd, note.replace(",", ";"))); log.flush()
            if now - t_line > 0.2:
                leg.check()
                line = "%s  %s  height %s m  %.2f V  vib %s  roll %+5.1f  pitch %+5.1f  | %s" % ("ARMED   " if d.armed else "disarmed", ("target %.1f m  motors %2d %%" % (tgt, d.out or 0)) if hold else "thr %2.0f %%" % thr, "  ?  " if h is None else "%+5.2f" % h, d.volt or 0, " ? " if d.vib is None else "%3.0f" % d.vib, d.roll, d.pitch, note)
                sz = term_size()
                if sz and len(line) >= sz.columns:         # never wrap: a wrapped line cannot be redrawn in place. The note stays, the fields on the right go
                    head, _, tail = line.partition("  | "); tail = "  | " + tail
                    line = (head[:max(0, sz.columns - 1 - len(tail))] + tail)[:sz.columns - 1]
                sys.stdout.write("\r\033[K" + line); sys.stdout.flush(); t_line = now
    except KeyboardInterrupt:
        pass                                   # Ctrl-C = stop: handled below
    finally:
        try:
            try:
                d.stop()                       # always: zero throttle + forced disarm
            except (BrokenPipeError, OSError):
                d.reconnect(); time.sleep(0.5); d.stop()
            d.release()
        except Exception as e:
            print("\ncould not reach the controller on exit (%s): it stops by its own failsafe after 1.5 s" % e)
        finally:
            termios.tcsetattr(fd, termios.TCSADRAIN, old)
            try: leg.hide()
            except Exception: pass
            print()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--link", choices=("auto", "udp", "tcp"), default="auto", help="auto (default) = UDP 14550, TCP 5760 if nothing comes over UDP in 3 s; udp or tcp = only that one")
    ap.add_argument("--host", default="auto", help="address of the bridge; auto (default) = find it: last address, dronebridge.local, then a scan")
    ap.add_argument("--payload", action="store_true", help="--hold: payload test, no automatic stop on motor power (no-lift cut and over-limit landing off)")
    ap.add_argument("--no-pin", action="store_true", help="print the key list once instead of keeping it on the last lines of the window")
    ap.add_argument("--check", action="store_true"); ap.add_argument("--dry", action="store_true")
    ap.add_argument("--max", type=float, default=60.0, help="throttle limit in percent (default 60, never above 75)")
    ap.add_argument("--min-volt", type=float, default=11.5); ap.add_argument("--tilt", type=float, default=6.0, help="tilt of the arrow keys in degrees (max 12)")
    ap.add_argument("--tap", type=float, default=0.3, help="seconds of tilt for one tap of an arrow key (0.15 to 0.6)")
    ap.add_argument("--max-tilt", type=float, default=35.0)
    ap.add_argument("--yaw-rate", type=float, default=30.0, help="turn rate of the z / x keys in degrees per second (max 90)")
    ap.add_argument("--height", action="store_true", help="no arming: show the height reading for 20 s")
    ap.add_argument("--max-time", type=float, default=60.0, help="lands by itself after this many seconds armed (0 = off)")
    ap.add_argument("--hold", action="store_true", help="height hold in the controller's ALT_HOLD mode, with a ceiling")
    ap.add_argument("--ceil", type=float, default=1.2, help="--hold: ceiling in metres (0.5 to 2)")
    ap.add_argument("--jump-height", type=float, default=0.6, help="--hold: target height of the j key in metres")
    ap.add_argument("--climb", type=float, default=0.4, help="--hold: fastest climb asked for, m/s (max 0.6)")
    ap.add_argument("--touch-vib", type=float, default=20.0, help="--hold: vibration level taken as touchdown while landing (hover was 5 to 8)")
    ap.add_argument("--lift-max", type=float, default=50.0, help="--hold: motor command in percent at which a take-off that has not lifted is cut")
    ap.add_argument("--gain", type=float, default=0.7, help="--hold: climb rate asked per metre of height error")
    ap.add_argument("--jump", type=float, default=50.0, help="throttle the j key ramps to, in percent (never above --max)")
    ap.add_argument("--trim-roll", type=float, default=0.0, help="constant lean in degrees, + = right (max 3)")
    ap.add_argument("--trim-pitch", type=float, default=0.0, help="constant lean in degrees, + = back / nose up (max 3)")
    a = ap.parse_args(); a.max = min(a.max, 75.0); a.tilt = max(1.0, min(a.tilt, 12.0)); a.tap = max(0.15, min(0.6, a.tap)); a.yaw_rate = max(5.0, min(90.0, a.yaw_rate))
    a.ceil = max(0.5, min(2.0, a.ceil)); a.climb = max(0.1, min(0.6, a.climb)); a.gain = max(0.3, min(2.0, a.gain))
    a.trim_roll = max(-3.0, min(3.0, a.trim_roll)); a.trim_pitch = max(-3.0, min(3.0, a.trim_pitch))
    if a.host == "auto":
        print("looking for the drone on the network ...")
        try: a.host, how = find_drone.wait(print, limit=60)
        except KeyboardInterrupt: sys.exit("\nstopped")
        if not a.host: sys.exit("drone not found: %s. Is its battery plugged in and is the Mac on the same Wi-Fi?" % how)
        print("drone found at %s (%s)" % (a.host, how))
    d = Drone(a.host, a.link); d.connect(); t = time.time()
    while time.time() - t < 1.5: d.poll(); time.sleep(0.05)
    try:
        check(d) if a.check else height(d) if a.height else fly(d, a)
    finally:
        d.l.close(); d.forget_udp()


if __name__ == "__main__":
    main()
