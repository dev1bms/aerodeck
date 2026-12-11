# AeroDeck Cockpit

The ground station app for macOS and iOS (SwiftUI, one target for both). It links AeroDeck Core and nothing else.

| Path | What |
|---|---|
| `project.yml` | XcodeGen 2.45.4 description; `xcodegen generate` writes `Q450Cockpit.xcodeproj` |
| `Q450Cockpit/` | the app: `Q450CockpitApp.swift`, screens in `Views/`, brand in `Brand.swift` and `Look.swift`, `DemoPilot.swift` (scripted pilot for pictures and unattended checks, Debug only) |
| `Brand/` | the AeroDeck brand kit: logo, lockups, icon sources, `make_brand.swift` ([Brand/README.md](Brand/README.md)) |
| `tools/` | screenshot and rehearsal scripts against the simulated aircraft |

Build and signing: [../docs/GETTING_STARTED.md](../docs/GETTING_STARTED.md). Internal names (`Q450Cockpit`) date from
the first aircraft; the product is AeroDeck. The bundle identifier is kept so that existing installs keep their data.
