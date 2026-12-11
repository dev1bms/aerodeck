# Architecture

```
 iPhone / Mac                                   aircraft
┌──────────────────────────────┐   Wi-Fi    ┌──────────────────┐ UART ┌──────────────────────────┐
│ AeroDeck Cockpit (SwiftUI)   │  TCP 5760  │ ESP32-S3         │57600 │ Flight controller        │
│  screens, pilot input        │◄──────────►│ DroneBridge      │◄────►│ ArduCopter 4.7.3         │
│ ──────────────────────────── │  UDP 14550 │ (AeroDeck Bridge)│      │ failsafes: link loss →   │
│ AeroDeck Core (Swift package)│  HTTP 80   └──────────────────┘      │ LAND, fence, battery     │
│  Session · Link · Telemetry  │                                      └──────────────────────────┘
│  Flight loop · Monitor       │
│  OutboundGate (only exit) ───┼──► every byte that leaves the app
└──────────────────────────────┘
```

## Core (`core/`, Swift package `AeroDeckCore`)

| Folder | Responsibility |
|---|---|
| `MAVLink/` | MAVLink 2 framing and CRC, the messages read, and `Outbound.swift`: **the only place that decides what may be sent** |
| `Link/` | TCP and UDP channels that accept nothing but approved bytes; link statistics; the outbound log |
| `Finder/` | finding the bridge on the network (last address, `dronebridge.local`, the bridge's own network), its HTTP API, recovery |
| `Setup/` | the bridge's own settings, changed only on the pilot's click |
| `Telemetry/` | one state value built from the messages received |
| `Session/` | `AircraftSession`: connects the pieces for the app |
| `Flight/` | the flight loop (a port of the reference pilot), the flight monitor and its cuts, profiles, height limits, the controller's safety settings |
| `Flights/` | flight records, the recorder, review, analytics, motor balance |
| `Analytics/` | a DataFlash (`.bin`) reader and the analysis of the controller's own logs (AeroDeck Analytics) |
| `Doctor/` | one read-only report on the aircraft and the link, from the pre-flight rules and its own checks (AeroDeck Doctor) |

`AeroDeckFake` is a simulated aircraft with listening sockets for tests and for running the app without hardware;
the app does not link it. `aerodeck` is the command-line companion: `fake`, `watch`, `doctor` (AeroDeck Doctor),
`relay`, `sitl` (the scenario runner of AeroDeck Lab), `analyze` (AeroDeck Analytics; `flight-report` is its old name),
`verify-log`, `verify-capture`.

No third-party dependencies: Foundation, Network, Observation and Security ship with the system.

## Three separate permissions

1. **Reading** needs nothing: heartbeat, message rates, parameter and log reads, the bridge's info pages.
2. **Flying** needs a `FlightPermit` the pilot turns on in this run of the app (never stored): mode changes to
   Stabilize / AltHold / Land, arm, disarm, RC override of channels 1-4. An arm also needs a fresh answer from the
   bridge that no other ground program is connected.
3. **Safety settings** need a `SafetyWritePermit` opened by the pilot's confirmation for exactly the names and values
   shown, for one minute, while the controller reports disarmed; only the link-loss action and the altitude fence.

Anything else (motor test, calibration, reboot, log erase, other parameter writes) cannot be built by the app:
there is no case for it. Details: [SAFETY_DESIGN.md](SAFETY_DESIGN.md).

## The reference pilot and the recordings

`lab/reference-pilot/fly_keys.py` is a small keyboard pilot in Python that flew the first real hover. The Swift
flight loop is a port of it. `lab/recordings/make_flight_vectors.py` runs the Python pilot through 67 scripted
situations (models of the aircraft, link and sensors) and stores every command and note; Core's tests replay each
recording through the Swift loop and require the same output **byte for byte**. A change to the flight logic is
therefore made in both programs and shows up as a reviewed change of recordings.

## The simulator

AeroDeck Lab runs ArduCopter's own SITL with the failsafe settings of the reference airframe and drives it through
`aerodeck relay` (a stand-in for the bridge) or `aerodeck sitl` (scripted scenarios with pass/fail checks).
SITL is a generic quadcopter: it compares behaviours; it does not predict a particular aircraft.

## Where the decisions are

Every rule above has a dated decision in [engineering/DECISIONS.md](engineering/DECISIONS.md). The history of how
the app was built is in [engineering/APP_PLAN.md](engineering/APP_PLAN.md).
