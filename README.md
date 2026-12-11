<p align="center"><img src="cockpit/Brand/svg/aerodeck-lockup-horizontal-dark.svg" alt="AeroDeck - Intelligent Flight Control" width="420"></p>

# AeroDeck

**An open drone ground-control ecosystem for macOS and iOS, built safety first.** AeroDeck talks MAVLink to an
ArduPilot flight controller through a Wi-Fi bridge, and every byte it may send passes one reviewed gate.

Website: https://aerodeck.devbms.com/ · Founder & Lead Maintainer: Belal Alswerki

> **Developer Preview.** AeroDeck is young. It has flown one aircraft, indoors, in short test flights between 7 and
> 10 December 2026, and three of them ended badly (a fall, a climb into the ceiling, and a propeller strike on the
> first height-hold hover). It is not certified for anything. Read [SAFETY.md](SAFETY.md) before you connect it to an
> aircraft, fly only where the law allows, and never trust a ground station, including this one, to keep you safe.

## What is in this repository

| Component | Folder | What it is | State |
|---|---|---|---|
| **AeroDeck Cockpit** | [`cockpit/`](cockpit/) | The SwiftUI ground station for macOS and iOS: connect, telemetry, the arming gate, direct control, flight review | builds from source |
| **AeroDeck Core** | [`core/`](core/) | Swift package under the app: MAVLink 2 codec, the outbound gate, link, telemetry, flight loop and safety monitor, flight records, `aerodeck` | 267 tests |
| **AeroDeck Bridge** | [`bridge/`](bridge/) | The air-side link: an ESP32-S3 running [DroneBridge](https://github.com/DroneBridge/ESP32) as a transparent UART to Wi-Fi bridge, and the Python MAVLink tools | guide + tools |
| **AeroDeck Hardware** | [`hardware/`](hardware/) | The reference airframe Q450-P1: parametric CadQuery frame, wiring, parameters | sources, unproven |
| **AeroDeck Lab** | [`lab/`](lab/) | ArduCopter SITL, the scenario runner, the reference keyboard pilot and 67 flight recordings shared by Python and Swift | available |
| **AeroDeck Analytics** | [`analytics/`](analytics/) | Flight-log analysis: `aerodeck analyze` for the controller's DataFlash logs, the app's flight records and ground logs; height and motion studies | one command + scripts |
| **AeroDeck Doctor** | [`doctor/`](doctor/) | Read-only checks: `aerodeck doctor` answers "is this aircraft and this link ready?" in one report | tested on the simulators |
| **AeroDeck Builder** | [`builder/`](builder/) | Build guide and commissioning tools for the reference airframe | guide |
| **AeroDeck Academy** | [`academy/`](academy/) | A learning path from the project's own lessons | 4 of 7 lessons |

Design and history: [docs/](docs/) ([architecture](docs/ARCHITECTURE.md), [safety design](docs/SAFETY_DESIGN.md),
[the engineering record](docs/engineering/)).

## Quick start (macOS)

Requirements: macOS 14 or later, Xcode 16 or later (Swift 6), Python 3.10 or later. Nothing else for the app.

```bash
git clone https://github.com/dev1bms/aerodeck.git
cd aerodeck/core && swift test                 # AeroDeck Core: 267 tests
cd ../cockpit && open Q450Cockpit.xcodeproj    # AeroDeck Cockpit: run the "Q450Cockpit" scheme on "My Mac"
```

The Mac build signs itself to run locally; no Apple account is needed. To run on an iPhone, set your own team in
`cockpit/Config/Local.xcconfig` (see [docs/GETTING_STARTED.md](docs/GETTING_STARTED.md)).

Without an aircraft: `swift run aerodeck fake --scenario bench` in `core/` starts a simulated aircraft; launch the app
with `--args -demoMAVLinkPort 15760 -demoHTTPPort 18080` ([docs/GETTING_STARTED.md](docs/GETTING_STARTED.md)). With the
ArduPilot simulator: [lab/sitl/README.md](lab/sitl/README.md).

## Principles

1. **One gate for everything that leaves the app.** Reading needs no permission; flying and writing safety settings
   are separate permissions the pilot turns on in each run. See [docs/SAFETY_DESIGN.md](docs/SAFETY_DESIGN.md).
2. **The aircraft protects itself.** Link loss, battery and fence actions live in the flight controller, never in the
   phone or the app.
3. **No invented precision.** The app shows only what a sensor measures; nothing is called "position hold" without
   a position sensor.
4. **Every rule has a decision and a test.** Decisions are numbered in [docs/engineering/DECISIONS.md](docs/engineering/DECISIONS.md);
   the flight logic is checked against recordings of the reference pilot, byte for byte.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) and [GOVERNANCE.md](GOVERNANCE.md); a first change, step by step:
[docs/FIRST_CONTRIBUTION.md](docs/FIRST_CONTRIBUTION.md). Security issues: [SECURITY.md](SECURITY.md).
Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).

## Licence

Copyright 2026 Belal Alswerki. Software [Apache-2.0](LICENSE), hardware design [CERN-OHL-P-2.0](hardware/LICENSE), documentation
[CC BY 4.0](LICENSES/CC-BY-4.0.txt). Which licence covers which files, third-party material and credits:
[LICENSING.md](LICENSING.md) and [NOTICE](NOTICE).
