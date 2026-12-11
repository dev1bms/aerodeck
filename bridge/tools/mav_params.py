#!/usr/bin/env python3
"""Read and write ArduPilot parameters over the DroneBridge TCP port.

  mav_params.py HOST dump FILE          save every parameter (NAME,VALUE,TYPE per line)
  mav_params.py HOST get NAME [NAME..]
  mav_params.py HOST set NAME=VALUE [NAME=VALUE..]   each write is read back
  mav_params.py HOST health             sensor health from SYS_STATUS (read only)

Transport is the system `nc` (HOST:5760): on this Mac, Python's own sockets are refused on the
local network ("No route to host") while system tools are allowed.
"""
import os, struct, subprocess, sys, time, fcntl

EXTRA = {0: 50, 1: 124, 20: 214, 21: 159, 22: 220, 23: 168}

def x25(data, crc=0xFFFF):
    for b in data:
        t = b ^ (crc & 0xFF); t = (t ^ (t << 4)) & 0xFF
        crc = ((crc >> 8) ^ (t << 8) ^ (t << 3) ^ (t >> 4)) & 0xFFFF
    return crc

class Link:
    def __init__(self, host, port=5760):
        self.p = subprocess.Popen(["nc", host, str(port)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0, start_new_session=True)  # own session: Ctrl-C must not kill the link
        fd = self.p.stdout.fileno(); fcntl.fcntl(fd, fcntl.F_SETFL, fcntl.fcntl(fd, fcntl.F_GETFL) | os.O_NONBLOCK)
        self.buf = b""; self.seq = 0
    def send(self, msgid, payload):
        body = struct.pack("<BBBBBBBBB", len(payload), 0, 0, self.seq, 255, 190, msgid & 255, (msgid >> 8) & 255, msgid >> 16) + payload
        self.seq = (self.seq + 1) & 255
        self.p.stdin.write(b"\xfd" + body + struct.pack("<H", x25(body + bytes([EXTRA[msgid]]))))
    def recv(self, wait=0.2):
        time.sleep(wait)
        try:
            d = self.p.stdout.read(65536)
            if d: self.buf += d
        except (BlockingIOError, TypeError):
            pass
        out = []; b = self.buf; i = 0
        while i + 12 <= len(b):
            if b[i] != 0xFD: i += 1; continue
            n = b[i + 1]
            if i + 12 + n > len(b): break
            msgid = b[i + 7] | b[i + 8] << 8 | b[i + 9] << 16
            crc = struct.unpack("<H", b[i + 10 + n:i + 12 + n])[0]
            if msgid in EXTRA and x25(b[i + 1:i + 10 + n] + bytes([EXTRA[msgid]])) == crc:
                out.append((b[i + 5], b[i + 6], msgid, b[i + 10:i + 10 + n])); i += 12 + n
            elif msgid in EXTRA: i += 1
            else: i += 12 + n
        self.buf = b[i:]
        return out
    def close(self):
        self.p.kill()

def pv(payload):
    p = payload + bytes(25 - len(payload))
    val, count, idx = struct.unpack_from("<fHH", p, 0)
    return p[8:24].rstrip(b"\0").decode(), val, count, idx, p[24]

def name16(n):
    return n.encode().ljust(16, b"\0")

def main():
    host, mode, args = sys.argv[1], sys.argv[2], sys.argv[3:]
    L = Link(host); t = time.time(); fc = None
    while time.time() - t < 8 and not fc:
        for s, c, m, p in L.recv():
            if m == 0 and c == 1: fc = (s, c)
    if not fc: sys.exit("no heartbeat from the flight controller")
    def read(n, tries=4):
        for _ in range(tries):
            L.send(20, struct.pack("<hBB", -1, *fc) + name16(n)); t = time.time()
            while time.time() - t < 1.5:
                for s, c, m, p in L.recv(0.1):
                    if m == 22 and pv(p)[0] == n: return pv(p)
        return None
    if mode == "get":
        for n in args:
            r = read(n); print(n, "=", "NOT FOUND" if r is None else "%g" % r[1])
    elif mode == "set":
        for a in args:
            n, v = a.split("="); v = float(v); before = read(n)
            if before is None: print(n, "NOT FOUND, skipped"); continue
            L.send(23, struct.pack("<fBB", v, *fc) + name16(n) + bytes([before[4]]))
            time.sleep(0.5); after = read(n)
            print("%s: %g -> %g %s" % (n, before[1], after[1] if after else float("nan"), "OK" if after and abs(after[1] - v) < 1e-4 else "FAILED"))
    elif mode == "health":
        st = None; t = time.time()
        while time.time() - t < 10 and not st:
            for s, c, m, p in L.recv(0.2):
                if m == 1 and (s, c) == fc: st = struct.unpack_from("<IIIHH", p + bytes(31))
        if not st: sys.exit("no SYS_STATUS in 10 s")
        pres, ena, ok, load, mv = st
        bits = [("gyro", 1), ("accel", 2), ("compass", 4), ("baro", 8), ("GPS", 32), ("AHRS", 0x200000), ("battery", 0x2000000), ("pre-arm checks", 0x10000000)]
        for n, b in bits:
            print("%-15s %s" % (n, "not present" if not pres & b else ("healthy" if ok & b else "NOT HEALTHY") + ("" if ena & b else " (disabled)")))
        print("battery %.2f V, load %.1f %%" % (mv / 1000, load / 10))
    elif mode == "dump":
        got = {}; total = None; L.send(21, struct.pack("<BB", *fc)); last = time.time()
        while time.time() - last < 5:
            for s, c, m, p in L.recv(0.1):
                if m == 22:
                    n, v, cnt, idx, ty = pv(p)
                    if idx != 0xFFFF: got[idx] = (n, v, ty)
                    total = cnt; last = time.time()
            if total and len(got) >= total: break
        for idx in [i for i in range(total or 0) if i not in got]:
            for _ in range(3):
                L.send(20, struct.pack("<hBB", idx, *fc) + bytes(16)); t = time.time(); ok = False
                while time.time() - t < 1 and not ok:
                    for s, c, m, p in L.recv(0.05):
                        if m == 22 and pv(p)[3] == idx: got[idx] = (pv(p)[0], pv(p)[1], pv(p)[4]); ok = True
                if ok: break
        with open(args[0], "w") as f:
            for i in sorted(got): f.write("%s,%g,%d\n" % got[i])
        print("saved %d of %s parameters to %s" % (len(got), total, args[0]))
    L.close()

if __name__ == "__main__":
    main()
