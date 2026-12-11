# AeroDeck Doctor

Read-only checks that answer "is this aircraft and this link ready?". Nothing here arms, changes a mode or writes
a parameter.

## `aerodeck doctor`: one report

```bash
cd core && swift build
.build/debug/aerodeck fake --scenario bench --seconds 120 &             # a fake aircraft on this computer
.build/debug/aerodeck doctor --mav-port 15760 --http-port 18080 --rest --out ../lab/out/doctor
```

It listens for about 12 s, judges what it heard with the app's own pre-flight rules, and prints one report:

| Group | What it checks |
|---|---|
| Link | the controller is heard; the message rates were confirmed; frames lost; checksum failures |
| Flight controller | firmware against the tested 4.7.3; motor outputs (`SERVOn_FUNCTION`, one motor per output); errors it reported; logging on |
| Safety settings | link-loss action and altitude fence for the chosen profile (`--profile indoor` or `outdoor`), the battery failsafe |
| Sensors and pre-flight | everything the app checks before a take-off: attitude, vibration, battery, height source, pre-arm messages |
| Bridge | its network mode (own network or joined to another), packet size (128 B advised), other programs connected |
| Rest check | with `--rest`: 20 s still on the bench, barometer noise and drift, level, compass (`--level-surface` if it stands level) |

The report ends with the audit of every byte it sent: heartbeats, message-rate requests, parameter reads and the
bridge's own pages, nothing else. The audit uses the outbound gate's own check.

- **Exit code** 1 when an item is critical or anything was sent outside reading, 0 otherwise.
- `--out DIR` writes `doctor-<time>.md` and `.json`; `--json` prints the JSON.
- The report leaves out addresses, network names, hardware addresses and the Wi-Fi password: the Doctor's code
  reads only the bridge's mode, packet size and serial speed. Still read a report before you share it.
- `--real` reads the real aircraft over its bridge. It refuses while `lab/reference-pilot/fly_keys.py` runs. The
  reference aircraft has not been read with it yet.
- `--all-params` reads every parameter; without it, only the ones the checks need.

Against [SITL](../lab/sitl/README.md): `lab/sitl/sitl_run.sh nogps`, then `aerodeck relay` and
`aerodeck doctor --mav-port 15761 --http-port 18081 --udp-port 14551`.

## Single-purpose tools

| Tool | What |
|---|---|
| `python3 bridge/tools/mav_params.py HOST health` | sensor health as the controller reports it (SYS_STATUS): present, enabled, healthy |
| `mav_probe.py PORT` | listens for MAVLink on a serial port and asks the autopilot for its firmware version (needs `pyserial`) |
| `mav_attitude.py HOST [SECONDS]` | roll, pitch and battery voltage, live; changes no parameter |
| `height_compare.py HOST` | props off, disarmed: the barometer against the controller's own height estimate at taped heights |

In the app, the pre-flight gate and the rest check do the same checks before every flight. A Doctor screen in the
app is planned for E3.
