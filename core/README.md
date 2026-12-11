# AeroDeck Core

The Swift package under AeroDeck Cockpit: MAVLink 2, the outbound gate, links, telemetry, the flight loop and
monitor, flight records, and `aerodeck`. No third-party dependencies.

```bash
swift build && swift test
swift run aerodeck            # lists the commands: fake, watch, doctor, relay, sitl, analyze, verify-log, verify-capture
```

Products: `AeroDeckCore` (the library the app links), `AeroDeckFake` (a simulated aircraft for tests and the tool),
`aerodeck`. Layout and responsibilities: [../docs/ARCHITECTURE.md](../docs/ARCHITECTURE.md).

Tests use Swift Testing. `Tests/AeroDeckCoreTests/Vectors/` holds MAVLink vectors, the flight recordings and a
synthetic DataFlash log, all made by `lab/recordings/`; never edit them by hand.
