#!/usr/bin/env python3
"""Privacy and secrets gate for the AeroDeck repository: run before every commit and in CI.

    python3 tools/privacy_scan.py [PATH ...]        default: the files Git tracks (or the whole tree outside Git)
    python3 tools/privacy_scan.py --history          every version of every file in every commit, plus each
                                                     commit's author, committer and message

Fails (exit 1) on: private or Tailscale IPv4 addresses, home-folder paths, e-mail addresses, Apple device ids,
MAC addresses, coordinates written as "lat, lon", private keys and common token formats, password assignments,
and files over 5 MB. Findings print as path:line kind, with the value masked. Allowed exceptions live in
tools/privacy_allow.txt ("path-glob<TAB>kind<TAB>value-regex<TAB>reason"; "*" matches any value). A local, untracked tools/privacy_denylist.local can add
exact strings that must never appear (names of home networks, devices, ...); it is read when present.
"""
import fnmatch, os, re, subprocess, sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
MAX_BYTES = 5 * 1024 * 1024
TEXT_EXT = {".py", ".sh", ".swift", ".md", ".yml", ".yaml", ".json", ".txt", ".html", ".css", ".js", ".svg",
            ".param", ".plist", ".entitlements", ".xcconfig", ".pbxproj", ".xcscheme", ".csv", ".toml", ".cfg", ""}
RULES = [
    ("private-ip", re.compile(r"\b(?:192\.168|10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7]))\.\d{1,3}\.\d{1,3}\b")),
    ("home-path", re.compile(r"/(?:Users|home)/(?!runner\b|you\b|USER\b|<)[A-Za-z0-9._-]+")),
    ("e-mail", re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.(?:com|net|org|es|io|dev|me|app|edu)\b")),
    ("device-id", re.compile(r"\b[0-9A-F]{8}-[0-9A-F]{16}\b|\b[0-9a-f]{40}\b")),
    ("mac-address", re.compile(r"\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b")),
    ("coordinates", re.compile(r"-?\b\d{1,2}\.\d{5,}\s*,\s*-?\d{1,3}\.\d{5,}\b")),
    ("private-key", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("token", re.compile(r"\b(?:ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|xox[bp]-[A-Za-z0-9-]{20,})\b")),
    ("password", re.compile(r"(?i)\b(?:pass(?:word|wd)?|psk|wifi_pass)\s*[:=]\s*[\"'][^\"'\s]{4,}[\"']")),
]


def tracked():
    try:
        out = subprocess.run(["git", "-C", ROOT, "ls-files", "-z"], capture_output=True, check=True).stdout
        files = [f for f in out.decode().split("\0") if f]
        if files: return files
    except (OSError, subprocess.CalledProcessError):
        pass
    found = []
    for base, dirs, names in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in {".git", ".build", "build", "DerivedData", "__pycache__", "node_modules", "dist", "out"}]
        found += [os.path.relpath(os.path.join(base, n), ROOT) for n in names]
    return found


def allow_list():
    rows = []
    p = os.path.join(ROOT, "tools", "privacy_allow.txt")
    if os.path.exists(p):
        for line in open(p, encoding="utf-8"):
            if line.strip() and not line.startswith("#"):
                parts = line.rstrip("\n").split("\t")
                if len(parts) < 4: sys.exit("privacy_allow.txt: need 4 tab-separated columns: %r" % line)
                rows.append((parts[0], parts[1], None if parts[2] == "*" else re.compile(parts[2])))
    return rows


def mask(v):
    return v[:2] + "…" if len(v) > 2 else "…"


def denylist():
    dl = os.path.join(ROOT, "tools", "privacy_denylist.local")
    if not os.path.exists(dl): return []
    return [l.strip() for l in open(dl, encoding="utf-8") if l.strip() and not l.startswith("#")]


def check(rel, data, allowed, deny, label=None):
    """Findings for one file's bytes. `label` names it in the output (a commit and path for --history)."""
    label = label or rel
    found = []
    if rel.endswith("privacy_denylist.local"): return found
    if len(data) > MAX_BYTES and not any(fnmatch.fnmatch(rel, g) and k == "large-file" for g, k, _ in allowed):
        found.append((label, 0, "large-file", "%.1f MB" % (len(data) / 1e6)))
    if os.path.splitext(rel)[1].lower() not in TEXT_EXT: return found
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        return found
    for n, line in enumerate(text.split("\n"), 1):
        for kind, rx in RULES:
            for m in rx.finditer(line):
                if any(fnmatch.fnmatch(rel, g) and k == kind and (v is None or v.fullmatch(m.group(0)))
                       for g, k, v in allowed): continue
                found.append((label, n, kind, mask(m.group(0))))
        for s in deny:
            if s and s in line: found.append((label, n, "denylist", mask(s)))
    return found


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], capture_output=True, check=True).stdout


def history(allowed, deny):
    """Every distinct (path, blob) in all commits, and every commit's metadata. Returns (items scanned, findings)."""
    findings, seen = [], set()
    commits = git("rev-list", "--all").decode().split()
    pairs = []
    for c in commits:
        for entry in git("ls-tree", "-r", "-z", c).decode().split("\0"):
            if not entry: continue
            meta, path = entry.split("\t", 1)
            mode, kind, blob = meta.split()
            if kind == "blob" and (path, blob) not in seen:
                seen.add((path, blob)); pairs.append((c, path, blob))
    for c, path, blob in pairs:
        findings += check(path, git("cat-file", "blob", blob), allowed, deny, "%s:%s" % (c[:7], path))
    # Commits may carry only GitHub's own addresses: an account's no-reply address, or GitHub's and its bots'
    # (Dependabot signs with GitHub's support address and is committed by its no-reply one). A 40-hex string in a commit
    # message is a commit hash (bots quote the versions they bump), not a device id.
    noreply = re.compile(r"(?:\d+\+)?[A-Za-z0-9-]+(?:\[bot\])?@users\.noreply\.github\.com|(?:no-?reply|support)@github\.com")
    commit_hash = re.compile(r"[0-9a-f]{40}")
    for c in commits:
        head = git("show", "-s", "--format=%an <%ae>%n%cn <%ce>%n%B", c).decode("utf-8", "replace")
        for n, line in enumerate(head.split("\n"), 1):
            for kind, rx in RULES + [("denylist", None)]:
                if rx is None:
                    hits = [s for s in deny if s and s in line]
                else:
                    hits = [m.group(0) for m in rx.finditer(line)
                            if not (kind == "e-mail" and noreply.fullmatch(m.group(0)))
                            and not (kind == "device-id" and commit_hash.fullmatch(m.group(0)))]
                for h in hits:
                    findings.append(("commit %s" % c[:7], n, kind, mask(h)))
    return len(pairs) + len(commits), findings, len(commits)


def main():
    allowed, deny = allow_list(), denylist()
    if sys.argv[1:] == ["--history"]:
        count, findings, ncommits = history(allowed, deny)
        what = "%d file versions and commits in %d commits" % (count, ncommits)
    else:
        files = sys.argv[1:] or tracked()
        findings = []
        for rel in files:
            path = os.path.join(ROOT, rel)
            if os.path.isfile(path):
                findings += check(rel, open(path, "rb").read(), allowed, deny)
        what = "%d files" % len(files)
    for rel, n, kind, v in findings:
        print("%s:%d\t%s\t%s" % (rel, n, kind, v))
    print("privacy scan: %s, %d findings" % (what, len(findings)))
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
