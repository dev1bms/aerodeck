#!/usr/bin/env python3
"""Read an ArduPilot DataFlash (.bin) log with no third-party library.

  df_read.py LOG.bin                 list message types with count and columns
  df_read.py LOG.bin NAME [NAME..]   print those messages as CSV

As a module: read(path, names=None) -> {name: {"cols": [...], "rows": [tuple, ...]}}
Field types follow AP_Logger/LogStructure.h of ArduCopter 4.7.3; c/C/e/E are scaled by 1/100 and
L (latitude/longitude) by 1e-7, as the ArduPilot tools do. Text fields are decoded to str.
"""
import struct, sys

TYPES = {"a": ("32h", 64), "b": ("b", 1), "B": ("B", 1), "h": ("h", 2), "H": ("H", 2), "i": ("i", 4),
         "I": ("I", 4), "f": ("f", 4), "d": ("d", 8), "n": ("4s", 4), "N": ("16s", 16), "Z": ("64s", 64),
         "c": ("h", 2), "C": ("H", 2), "e": ("i", 4), "E": ("I", 4), "L": ("i", 4), "M": ("B", 1),
         "q": ("q", 8), "Q": ("Q", 8), "g": ("e", 2)}
SCALE = {"c": 0.01, "C": 0.01, "e": 0.01, "E": 0.01, "L": 1e-7}

class Fmt:
    def __init__(self, mtype, length, name, fmt, cols):
        self.type, self.length, self.name, self.fmt, self.cols = mtype, length, name, fmt, cols
        self.st = struct.Struct("<" + "".join(TYPES[c][0] for c in fmt))
        self.scale = [(i, SCALE[c]) for i, c in enumerate(self.fmtflat()) if c in SCALE]
        self.text = [i for i, c in enumerate(self.fmtflat()) if c in "nNZ"]
        self.array = "a" in fmt
    def fmtflat(self):
        return [c for c in self.fmt]
    def decode(self, buf, at):
        v = self.st.unpack_from(buf, at)
        if self.array:                       # an int16[32] field unpacks to 32 values: keep it as one tuple
            out = []; k = 0
            for c in self.fmt:
                if c == "a": out.append(v[k:k + 32]); k += 32
                else: out.append(v[k]); k += 1
            v = out
        else:
            v = list(v)
        for i, s in self.scale: v[i] = v[i] * s
        for i in self.text: v[i] = v[i].split(b"\0", 1)[0].decode("ascii", "replace")
        return tuple(v)

def read(path, names=None):
    buf = open(path, "rb").read()
    fmts = {128: Fmt(128, 89, "FMT", "BBnNZ", ["Type", "Length", "Name", "Format", "Columns"])}
    out = {}; i = 0; n = len(buf); bad = 0
    want = set(names) if names else None
    while i + 3 <= n:
        if buf[i] != 0xA3 or buf[i + 1] != 0x95:
            nxt = buf.find(b"\xa3\x95", i + 1); bad += 1
            if nxt < 0: break
            i = nxt; continue
        f = fmts.get(buf[i + 2])
        if f is None or i + f.length > n:
            i += 1; bad += 1; continue
        try:
            row = f.decode(buf, i + 3)
        except (struct.error, UnicodeDecodeError):
            i += 1; bad += 1; continue
        if f.type == 128:
            t, ln, name, fmt, cols = row
            try:
                fmts[t] = Fmt(t, ln, name, fmt, cols.split(","))
            except KeyError:
                pass
        if want is None or f.name in want:
            d = out.setdefault(f.name, {"cols": f.cols, "rows": []}); d["rows"].append(row)
        i += f.length
    out["_meta"] = {"cols": ["bytes", "resyncs"], "rows": [(n, bad)]}
    return out

def col(log, name, column):
    d = log.get(name)
    if not d: return []
    k = d["cols"].index(column)
    return [r[k] for r in d["rows"]]

if __name__ == "__main__":
    path, names = sys.argv[1], sys.argv[2:]
    log = read(path, names or None)
    if not names:
        for k in sorted(log):
            print("%-6s %7d  %s" % (k, len(log[k]["rows"]), ",".join(log[k]["cols"])))
    else:
        for k in names:
            if k not in log: continue
            print(",".join(["msg"] + log[k]["cols"]))
            for r in log[k]["rows"]: print(",".join([k] + [str(x) for x in r]))
