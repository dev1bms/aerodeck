# AeroDeck Doctor

Read-only checks that answer "is this aircraft and this link ready?". Nothing here arms, changes a mode or writes
a parameter. One combined report is planned (E2); today:

| Tool | What |
|---|---|
| `python3 bridge/tools/mav_params.py HOST health` | sensor health as the controller reports it (SYS_STATUS): present, enabled, healthy |
| `mav_probe.py PORT` | listens for MAVLink on a serial port and asks the autopilot for its firmware version (needs `pyserial`) |
| `mav_attitude.py HOST [SECONDS]` | roll, pitch and battery voltage, live; changes no parameter |
| `height_compare.py HOST` | props off, disarmed: the barometer against the controller's own height estimate at taped heights |

In the app, the pre-flight gate and the rest check do the same before every flight.
