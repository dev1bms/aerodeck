#!/usr/bin/env python3
"""Download the flight controller's onboard (DataFlash) logs over the DroneBridge TCP port. Read only.

  mav_logs.py HOST list                      list the logs on the controller
  mav_logs.py HOST get OUTDIR [ID ..|all]    download logs, newest first (all = every log)
  mav_logs.py HOST wait-get OUTDIR [all]     wait up to 30 min for the controller to appear, then get

Sends only LOG_REQUEST_LIST, LOG_REQUEST_DATA and LOG_REQUEST_END. It never erases a log, never arms,
never sends RC or parameters. It refuses to start, and stops, if the controller reports armed.
Missing pieces (link drops) are asked for again until the file is complete; an incomplete file is
kept as .partial. Progress goes to OUTDIR/progress.txt.
"""
import hashlib, os, struct, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bridge", "tools"))
import mav_params as mp

mp.EXTRA.update({1: 124, 117: 128, 118: 56, 119: 116, 120: 134, 122: 203})
CHUNK = 90

class Fc:
    def __init__(self, host, wait=8):
        self.L = mp.Link(host); self.sys = None; self.armed = None; self.hb = 0; t = time.time()
        while time.time() - t < wait and self.sys is None:
            self.pump(0.2)
        if self.sys is None:
            self.L.close(); raise RuntimeError("no heartbeat from the flight controller")
    def pump(self, wait=0.05):
        out = []
        for s, c, m, p in self.L.recv(wait):
            if m == 0 and c == 1:
                q = p + bytes(9 - len(p)); self.sys = s; self.hb = time.time(); self.armed = bool(q[6] & 128)
            else:
                out.append((m, p))
        if self.armed:
            raise RuntimeError("the controller reports ARMED: stopping, nothing more is sent")
        return out
    def send(self, msgid, payload):
        assert msgid in (117, 119, 122)          # read-only log requests, nothing else
        self.L.send(msgid, payload)
    def close(self):
        try: self.send(122, struct.pack("<BB", self.sys, 1))
        finally: self.L.close()

def entries(fc, tries=3):
    got = {}
    for _ in range(tries):
        fc.send(117, struct.pack("<HHBB", 0, 0xFFFF, fc.sys, 1)); t = time.time(); total = None
        while time.time() - t < 4:
            for m, p in fc.pump(0.1):
                if m == 118:
                    q = p + bytes(14 - len(p)); utc, size, lid, n, last = struct.unpack_from("<IIHHH", q)
                    total = n
                    if n: got[lid] = (size, utc)
                    t = min(t, time.time() - 2.5)   # keep listening a little after each entry
            if total is not None and len(got) >= total: return got, total
        if total == 0: return got, 0
    return got, len(got)

def download(fc, lid, size, out, say):
    data = bytearray(size); have = bytearray(size); t0 = time.time(); last_log = 0
    def missing():
        gaps = []; i = have.find(0)
        while i != -1:
            j = have.find(1, i)
            j = size if j == -1 else j
            while j - i > 65536: gaps.append((i, 65536)); i += 65536
            gaps.append((i, j - i)); i = have.find(0, j)
        return gaps
    rounds = 0; stall = 0
    while True:
        gaps = missing()
        if not gaps: break
        rounds += 1
        if rounds > 400 or stall >= 6:
            break
        before = have.count(1)
        for ofs, cnt in gaps[:4]:
            fc.send(119, struct.pack("<IIHBB", ofs, cnt, lid, fc.sys, 1)); quiet = time.time()
            end = ofs + cnt
            while time.time() - quiet < 2.0:
                for m, p in fc.pump(0.05):
                    if m != 120: continue
                    q = p + bytes(97 - len(p)); o, i, n = struct.unpack_from("<IHB", q)
                    if i != lid or n == 0: continue
                    n = min(n, size - o) if o < size else 0
                    data[o:o + n] = q[7:7 + n]; have[o:o + n] = b"\1" * n; quiet = time.time()
                if have.find(0, ofs, end) == -1: break
                if time.time() - last_log > 5:
                    last_log = time.time(); got = have.count(1); dt = time.time() - t0
                    say("log %d: %d / %d bytes (%.0f %%), %.1f KB/s, elapsed %d s" % (lid, got, size, 100 * got / size, got / dt / 1024, dt))
        stall = stall + 1 if have.count(1) == before else 0
    got = have.count(1); dt = time.time() - t0; ok = got == size
    path = os.path.join(out, "log_%03d.bin%s" % (lid, "" if ok else ".partial"))
    with open(path, "wb") as f: f.write(data)
    sha = hashlib.sha256(data).hexdigest()
    say("log %d: %s, %d of %d bytes in %d s (%.1f KB/s), sha256 %s -> %s" % (lid, "COMPLETE" if ok else "INCOMPLETE", got, size, dt, got / max(dt, 1) / 1024, sha[:16], os.path.basename(path)))
    return ok

def main():
    host, mode = sys.argv[1], sys.argv[2]
    if mode == "list":
        fc = Fc(host)
        try:
            got, n = entries(fc)
            print("controller system %d, armed %s, %d logs" % (fc.sys, fc.armed, n))
            for lid in sorted(got): print("  log %3d  %9d bytes  utc %d" % (lid, got[lid][0], got[lid][1]))
        finally: fc.close()
        return
    out = sys.argv[3]; ids = sys.argv[4:] or ["all"]; os.makedirs(out, exist_ok=True)
    prog = open(os.path.join(out, "progress.txt"), "a", buffering=1)
    def say(s):
        line = time.strftime("%H:%M:%S ") + s; print(line, flush=True); prog.write(line + "\n")
    if mode == "wait-get":
        t = time.time(); fc = None
        say("waiting for the controller's heartbeat (up to 30 min)")
        while time.time() - t < 1800 and fc is None:
            try: fc = Fc(host, wait=6)
            except RuntimeError as e:
                if "ARMED" in str(e): raise
                time.sleep(4)
        if fc is None: say("no controller within 30 min"); sys.exit(2)
    else:
        fc = Fc(host)
    try:
        say("controller system %d, disarmed" % fc.sys)
        got, n = entries(fc)
        say("%d logs: %s" % (n, ", ".join("%d (%d B, utc %d)" % (k, got[k][0], got[k][1]) for k in sorted(got))))
        want = sorted(got, reverse=True) if ids == ["all"] else [int(i) for i in ids]
        for lid in want:
            if os.path.exists(os.path.join(out, "log_%03d.bin" % lid)): say("log %d already here" % lid); continue
            download(fc, lid, got[lid][0], out, say)
        say("done")
    finally:
        fc.close()

if __name__ == "__main__":
    main()
