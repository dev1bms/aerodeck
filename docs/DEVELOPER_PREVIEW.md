# Developer Preview

The first public state of AeroDeck, for developers, not for pilots who want a finished product.
Tag: `v0.5.0-preview.1`, 11 December 2026, when the repository became public.

## What works

- AeroDeck Cockpit 0.5.0 (the flight logic of 0.4.3) for macOS and iOS, built from source: finding the bridge, telemetry, the pre-flight gate,
  flying in AltHold with keyboard, touch or direct control, STOP, the automatic cuts and landings, flight records,
  review and replay.
- AeroDeck Core with 245 tests, including 67 byte-for-byte recordings of the reference pilot.
- AeroDeck Lab: ArduCopter 4.7.3 SITL with scripted scenarios; a simulated aircraft for running the app anywhere.
- Python tools for the bridge, logs, diagnostics and commissioning; the reference airframe's sources.

## What does not work yet, or is not proven

- One aircraft has flown, indoors, in short test flights (7 to 10 December 2026: tethered, then free). A fall, a
  climb into the ceiling and a propeller strike on the first height-hold hover are recorded and reviewed in the
  engineering record (B11, D60, B32). The aircraft is still under inspection. Treat every flight feature as
  experimental.
- No position or velocity sensor is supported: no position hold, and the aircraft drifts after each lean.
- Indoors every height is the raw barometer; the controller's own estimate is not yet used by any rule.
- One controller (ArduCopter) and one bridge (DroneBridge over Wi-Fi) are supported; only quadcopters in X.
- No signed or notarised binaries: build from source. No App Store version.
- The hardware build needs helpers not yet published (the Bambu Studio project generator); STL and STEP are
  included.
- MAVLink 2 signing is not used: the bridge's Wi-Fi must be trusted.

The full, dated list of open problems: [engineering/AERODECK_REAL_FLIGHT.md](engineering/AERODECK_REAL_FLIGHT.md)
("Closing the stability phase").
