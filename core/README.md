# AeroDeck Core

The Swift package under AeroDeck Cockpit: MAVLink 2, the outbound gate, links, telemetry, the flight loop and
monitor, flight records, and `aerodeck`. No third-party dependencies.

```bash
swift build && swift test
swift run aerodeck            # lists the commands: fake, watch, relay, sitl, flight-report, verify-log, verify-capture
```

Products: `AeroDeckCore` (the library the app links), `AeroDeckFake` (a simulated aircraft for tests and the tool),
`aerodeck`. Layout and responsibilities: [../docs/ARCHITECTURE.md](../docs/ARCHITECTURE.md). The package and tool
names come from the first aircraft and are planned to become `AeroDeckCore` / `aerodeck` before the first public tag.

Tests use Swift Testing. `Tests/AeroDeckCoreTests/Vectors/` holds MAVLink vectors and the flight recordings made by
`lab/recordings/`; never edit them by hand.
