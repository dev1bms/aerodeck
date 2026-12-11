#!/usr/bin/env python3
"""CI check: the recordings in core/Tests/AeroDeckCoreTests/Vectors are exactly what the Python generators make today.

    python3 tools/check_recordings.py

Runs lab/recordings/make_vectors.py, make_flight_vectors.py and make_dataflash_vector.py, then compares every file with the committed one
(Git HEAD). Compressed recordings (.json.z) are compared after decompression, so a different zlib build cannot fail
the check; the content must be identical. The working tree is put back as committed afterwards.
"""
import os, subprocess, sys, zlib

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
VEC = "core/Tests/AeroDeckCoreTests/Vectors"


def git(*args, binary=False):
    r = subprocess.run(["git", "-C", ROOT] + list(args), capture_output=True, check=True)
    return r.stdout if binary else r.stdout.decode()


def content(path, data):
    return zlib.decompress(data, -15) if path.endswith(".z") else data  # raw DEFLATE, as Apple's NSData .zlib writes it


def main():
    for gen in ("lab/recordings/make_vectors.py", "lab/recordings/make_flight_vectors.py", "lab/recordings/make_dataflash_vector.py"):
        subprocess.run([sys.executable, "-B", os.path.join(ROOT, gen)], cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
    committed = set(git("ls-files", VEC).split())
    now = set()
    for base, _, files in os.walk(os.path.join(ROOT, VEC)):
        now |= {os.path.relpath(os.path.join(base, f), ROOT) for f in files}
    bad = sorted((committed ^ now))
    for p in sorted(committed & now):
        if content(p, git("show", "HEAD:" + p, binary=True)) != content(p, open(os.path.join(ROOT, p), "rb").read()):
            bad.append(p)
    git("checkout", "--", VEC)
    for p in now - committed:
        os.remove(os.path.join(ROOT, p))
    for p in bad: print("DIFFERS:", p)
    print("recordings: %d files, %d differ" % (len(committed), len(bad)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
