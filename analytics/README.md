# AeroDeck Analytics

Turning logs into answers.

## `aerodeck analyze`: one command for every log

```bash
cd core && swift build
.build/debug/aerodeck analyze --out ../lab/out/analysis LOG.bin flight.json fly_keys.csv
```

It recognises each file by its content and writes `NAME.md` and `NAME.json` per file:

| Log | What the report holds |
|---|---|
| Flight controller DataFlash (`.bin`, from the controller's card or `mav_logs.py get`) | firmware, frame and the motor on each output (`SERVOn_FUNCTION`); key parameters; a timeline of arming, modes, errors and events; for each armed stretch its modes, heights, battery, throttle, vibration, clipping, motor outputs and time at the output limit |
| the same, steady hover | where the aircraft hovered still: mean output per motor, left/right, front/back and CW/CCW balance |
| the same, compass | how the compass field moves with throttle (the motor current's effect on it) |
| the app's flight record (`.json`) | the app's own flight review: abnormal readings, the asked height, responses to commands; its readings as `NAME.csv` |
| `fly_keys.py` log (`.csv`) | the same review and `NAME.csv` |

The last two of these ground-side logs are compared in `compare.md`.

Exit code 1 if a file could not be read. Its old name, `aerodeck flight-report`, still works.

The DataFlash reader is part of Core (`core/Sources/AeroDeckCore/Analytics/`) and has no third-party code. Its tests
check it against `df_read.py` on a synthetic log (`lab/recordings/make_dataflash_vector.py`). On the reference
aircraft's own logs it gives the same steady-hover and compass numbers as the project's earlier Python analysis.

**Before you share a report:** the controller's unique id is replaced with `<id>`. The report shows GPS status and
satellite count only, never positions. Logs themselves carry the board's serial number and, outdoors, positions: do
not publish them.

## Scripts

| Script | What |
|---|---|
| `mav_logs.py HOST list` / `get OUTDIR` | lists and downloads the flight controller's on-board DataFlash logs over the bridge |
| `df_read.py FILE.bin` | reads ArduPilot DataFlash logs (message formats, chosen messages to CSV) |
| `height_sources.py DIR` | compares the height sources recorded by `aerodeck sitl --only estimate` |
| `smooth_summary.py smooth.csv` | summarises the motion-smoothing study of `aerodeck sitl --only smooth` |
