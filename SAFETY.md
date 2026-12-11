# Safety

**AeroDeck is experimental software for experimental aircraft. Using it can injure people and damage property.**
It comes without any warranty (Apache-2.0 sections 7 and 8, CERN-OHL-P-2.0 section 5). You are the pilot in command and responsible for
complying with the aviation rules where you fly.

## Before you connect AeroDeck to an aircraft

- Take the propellers off for every bench test, every parameter change and every first run of a new build.
- Set the aircraft's own failsafes first (link loss, battery, fence) in the flight controller. AeroDeck never replaces
  them: if the phone, the app or the Wi-Fi stops, only the flight controller can still land the aircraft.
- Run your change in the simulator first ([lab/sitl/README.md](lab/sitl/README.md)).
- Keep people and animals away; keep a physical way to cut power within reach.

## What AeroDeck does and does not do

- It reads telemetry without any permission. To fly, the pilot turns on a flight permit in each run of the app; it is
  never stored. To change safety settings, a second, one-minute permit for exactly the values shown.
- It can stop the motors at once (STOP, a forced disarm) and has automatic cuts and landings described in
  [docs/SAFETY_DESIGN.md](docs/SAFETY_DESIGN.md). They are aids, not guarantees: the height ceiling is not a
  guarantee, and indoors every height is a raw barometer reading with tenths of a metre of error.
- It has **no position hold**: without a position sensor (GPS outdoors, optical flow indoors) nothing stops the
  aircraft drifting, and the app does not pretend otherwise.

## Known limits of the Developer Preview

The open problems are listed honestly in
[docs/engineering/AERODECK_REAL_FLIGHT.md](docs/engineering/AERODECK_REAL_FLIGHT.md) ("Closing the stability phase")
and [docs/DEVELOPER_PREVIEW.md](docs/DEVELOPER_PREVIEW.md).
