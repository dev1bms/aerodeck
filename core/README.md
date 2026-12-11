# AeroDeck Core

The Swift package under AeroDeck Cockpit: MAVLink 2, the outbound gate, links, telemetry, the flight loop and
monitor, flight records, and `q450-tool`. No third-party dependencies.

```bash
swift build && swift test
swift run q450-tool            # lists the commands: fake, watch, relay, sitl, flight-report, verify-log, verify-capture
```

Products: `Q450Core` (the library the app links), `Q450Fake` (a simulated aircraft for tests and the tool),
`q450-tool`. Layout and responsibilities: [../docs/ARCHITECTURE.md](../docs/ARCHITECTURE.md). The package and tool
names come from the first aircraft and are planned to become `AeroDeckCore` / `aerodeck` before the first public tag.

Tests use Swift Testing. `Tests/Q450CoreTests/Vectors/` holds MAVLink vectors and the flight recordings made by
`lab/recordings/`; never edit them by hand.
