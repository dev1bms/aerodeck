# AeroDeck Analytics

Turning logs into answers. Today these are scripts; one `aerodeck analyze` command is planned (E2).

| Script | What |
|---|---|
| `mav_logs.py HOST list` / `get OUTDIR` | lists and downloads the flight controller's on-board DataFlash logs over the bridge |
| `df_read.py FILE.bin` | reads ArduPilot DataFlash logs (message formats, chosen messages to CSV) |
| `height_sources.py DIR` | compares the height sources recorded by `q450-tool sitl --only estimate` |
| `smooth_summary.py smooth.csv` | summarises the motion-smoothing study of `q450-tool sitl --only smooth` |

The app's own flight review and records (Core `Flights/`) and `q450-tool flight-report` cover the ground-side logs.
Flight logs can contain the aircraft's serial numbers and, outdoors, positions: check before you share one.
