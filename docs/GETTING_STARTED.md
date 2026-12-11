# Getting started

Tested on macOS 27 with Xcode 27 (Swift 6). The app targets macOS 14 and iOS 17 or later.

## 1. Core and its tests

```bash
cd core
swift build
swift test            # 267 tests in 44 suites, about a minute on an Apple-silicon Mac
```

## 2. The app (AeroDeck Cockpit)

```bash
cd cockpit
open Q450Cockpit.xcodeproj           # scheme "Q450Cockpit", destination "My Mac" or an iOS simulator
# or from the command line:
xcodebuild build -project Q450Cockpit.xcodeproj -scheme Q450Cockpit -destination 'platform=macOS' -derivedDataPath build/DerivedData
open build/DerivedData/Build/Products/Debug/AeroDeck.app
```

The project is generated from `cockpit/project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.45.4;
after editing `project.yml`, run `xcodegen generate` in `cockpit/`.

**Signing.** The Mac build is signed to run locally (ad hoc), sandboxed, with outgoing connections only. For an
iPhone, create `cockpit/Config/Local.xcconfig` (Git ignores it):

```
DEVELOPMENT_TEAM = ABCDE12345
CODE_SIGN_STYLE = Automatic
PRODUCT_BUNDLE_IDENTIFIER = com.example.aerodeck
```

## 3. Run it without an aircraft

```bash
cd core && swift run aerodeck fake --scenario bench        # terminal 1: a simulated aircraft and bridge (ports 15760 / 18080)
open ../cockpit/build/DerivedData/Build/Products/Debug/AeroDeck.app --args -demoMAVLinkPort 15760 -demoHTTPPort 18080
```

Scenarios: `bench`, `hover`, `flaky`, `flight`. Debug builds only; the welcome screen is skipped against the fake.

The command-line tools work against the same fake aircraft, in a second terminal in `core/`:

```bash
swift run aerodeck doctor --mav-port 15760 --http-port 18080            # AeroDeck Doctor: one read-only report
swift run aerodeck analyze --out ../lab/out/b32 Tests/AeroDeckCoreTests/Vectors/flight_b32_app.csv   # AeroDeck Analytics
```

The fake's bench settings are those of an aircraft not yet set for indoors, so the Doctor reports two critical items
(link-loss action and altitude fence) and exits with code 1. See [doctor/README.md](../doctor/README.md) and
[analytics/README.md](../analytics/README.md).

## 4. Run it against ArduPilot's own simulator

See [lab/sitl/README.md](../lab/sitl/README.md): build ArduCopter 4.7.3 SITL once, then `lab/sitl/sitl_run.sh` and
`aerodeck sitl` (scripted scenarios with pass/fail checks) or `aerodeck relay` plus the app.

## 5. Python tools

Python 3.10 or later, standard library only (`pyserial` for the two serial tools in `builder/tools/` and
`doctor/mav_probe.py`). The tools talk to the bridge through the system `nc` command.

## 6. Before a pull request

```bash
tools/check_all.sh            # what CI runs: privacy scan, Python compile, recordings, website build, Core tests
python3 -B lab/recordings/make_flight_vectors.py && cd core && swift test     # if you touched the flight logic
```

A first contribution, step by step: [FIRST_CONTRIBUTION.md](FIRST_CONTRIBUTION.md).
