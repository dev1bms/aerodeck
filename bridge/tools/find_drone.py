#!/usr/bin/env python3
"""Find the Q450-P1 on the network: the address of its DroneBridge (ESP32 Wi-Fi bridge, MAVLink on TCP 5760).

  find_drone.py           look now and print the address
  find_drone.py --wait    keep looking until the drone joins the network (start this, then switch the drone on):
                          prints the address, rings the terminal bell and shows a macOS notification

Order: the address that worked last time (ground/.last_host), then the bridge's own name dronebridge.local (it
announces itself by mDNS), then every address of the Mac's /24 network. A hit is a device with TCP 5760 open whose
/api/system/info page says DroneBridge. Nothing is sent to the flight controller and no setting is read.
The connect tests go through the system `nc` and `curl`: Python's own sockets are refused on the local network on
this Mac (see firmware/tools/mav_params.py). fly_keys.py uses find() when it is started without --host.
"""
import concurrent.futures as cf, os, re, socket, subprocess, sys, threading, time

PORT = 5760
NAME = "dronebridge.local"
CACHE = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".last_host")
IP_RE = re.compile(r"^\d{1,3}(\.\d{1,3}){3}$")


def run(cmd, timeout):
    try: return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except (subprocess.TimeoutExpired, OSError): return None


def port_open(ip, t=2):
    r = run(["nc", "-z", "-G", str(t), "-w", str(t), ip, str(PORT)], t + 2)
    return bool(r and r.returncode == 0)


def is_bridge(ip):
    r = run(["curl", "-s", "-m", "3", "http://%s/api/system/info" % ip], 5)
    return bool(r and "db_build_version" in r.stdout)


def resolve(name=NAME, t=3.0):
    """IPv4 address of a name through the system resolver (mDNS for .local), or None. A missing .local name
    blocks for seconds, so the lookup runs in a thread that is left behind after t seconds."""
    box = []
    def work():
        try: box.append(socket.gethostbyname(name))
        except OSError: pass
    th = threading.Thread(target=work, daemon=True); th.start(); th.join(t)
    return box[0] if box else None


def my_net():
    """First three numbers of the Mac's address on its default network interface, e.g. '192.168.1'."""
    r = run(["route", "-n", "get", "default"], 3)
    m = re.search(r"interface:\s*(\S+)", r.stdout) if r else None
    r = run(["ipconfig", "getifaddr", m.group(1)], 3) if m else None
    ip = r.stdout.strip() if r else ""
    return ip.rsplit(".", 1)[0] if IP_RE.match(ip) else None


def scan(net):
    ips = ["%s.%d" % (net, i) for i in range(1, 255)]
    with cf.ThreadPoolExecutor(64) as ex:
        return [ip for ip, ok in zip(ips, ex.map(port_open, ips)) if ok]


def save(ip):
    try:
        with open(CACHE, "w") as f: f.write(ip + "\n")
    except OSError: pass


def find(say=lambda x: None):
    """(address, how it was found), or (None, reason)."""
    try: last = open(CACHE).read().strip()
    except OSError: last = ""
    if IP_RE.match(last) and port_open(last, 1) and is_bridge(last): return last, "same address as last time"
    ip = resolve()
    if ip and port_open(ip, 2):
        save(ip); return ip, "by its name " + NAME
    net = my_net()
    if not net: return None, "the Mac has no network address: is its Wi-Fi on?"
    say("scanning %s.1 to %s.254 ..." % (net, net))
    hits = scan(net)
    good = [h for h in hits if is_bridge(h)] or (hits if len(hits) == 1 else [])
    if len(good) == 1:
        save(good[0]); return good[0], "found by scanning the network"
    if good: return None, "more than one bridge answers (%s): pass one with --host" % ", ".join(good)
    return None, "no device with port %d open on %s.x" % (PORT, net)


def wait(say=lambda x: None, limit=None, every=2.0):
    """find() again and again until the bridge is there or `limit` seconds have passed."""
    t0 = time.time()
    while True:
        ip, how = find(say)
        if ip or (limit is not None and time.time() - t0 > limit): return ip, how
        time.sleep(every)


def main():
    waiting = "--wait" in sys.argv[1:]
    if waiting: print("waiting for the drone to join this network (Ctrl-C to stop) ...")
    try:
        ip, how = wait(limit=None) if waiting else find(print)
    except KeyboardInterrupt:
        sys.exit("\nstopped")
    if not ip: sys.exit("drone not found: %s. Is its battery plugged in? It needs about 20 s to join the Wi-Fi." % how)
    print("drone: %s   (%s)" % (ip, how))
    if waiting:
        sys.stdout.write("\a"); sys.stdout.flush()
        run(["osascript", "-e", 'display notification "%s" with title "Q450-P1 connected"' % ip], 5)


if __name__ == "__main__":
    main()
