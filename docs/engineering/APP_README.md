# AeroDeck - ground control station (app stages A1-A4)

*[image kept in the private lab notebook: aerodeck-banner.png]*

**AeroDeck · Intelligent Flight Control** (decision D70, brief `../docs/BRIEF_BRAND_AERODECK.md`): a drone ground
control station for macOS and iOS. Today it is set up for one aircraft, the Q450-P1; the brand never names an
aircraft. Brand kit, colours, icon and rules: `Brand/README.md`.

Stage A1 of `../docs/APP_PLAN.md`: the aircraft appears by itself, and a read-only cockpit shows what its flight
controller reports. One SwiftUI project for the Mac and the iPhone. No external dependencies.

**Name and look are decided (D70); the identifiers stay.** The app shows "AeroDeck" everywhere (system name,
menus, windows, screens). The bundle identifier `dev.q450p1.cockpit`, the data folder `Q450Cockpit` and the
Keychain service `Q450Cockpit.bridge` are unchanged on purpose: a new identifier would start from an empty app
(flights, settings and the bridge password would stay behind). The Xcode target and the Swift names also keep
`Q450Cockpit`; nobody sees them. Changing the identifier belongs with the App Store release, together with a move
of the data.

## What it may send (read this first)

The propellers are on the aircraft, so the app is built around one rule: **its read-only station cannot command
the aircraft.** Since stage A2 (D44) it may also ask read-only questions (version, parameters, on-board logs) and, on
the pilot's click while the controller reports disarmed, change the bridge's own settings (packet size, its own
network and back). The read-only station still cannot arm, change mode, move the aircraft, test a motor or write a
parameter. Two separate permissions, each opened only by the pilot and described below, go further: flying
(stage A3: arm, modes, sticks, on the Mac and since A4 on the iPhone) and writing the nine safety settings of the
Indoor / Outdoor profile while disarmed (stage A4, D65). Nothing else can be written.

- Everything that leaves the app passes `OutboundGate` (`Q450Core/Sources/Q450Core/MAVLink/Outbound.swift`).
  The list of what it can build is at the top of that file: without a permission only questions (heartbeat,
  telemetry rates, parameter and log reads) and the bridge pages it needs (info, stats, its client list, its own
  settings on the pilot's click). Arm, disarm, mode change and RC override exist only under the fly permission,
  parameter writes only under the safety permission (nine names, 60 s, disarmed); there is no motor test, log erase,
  reboot or calibration.
- `TCPChannel.send` is the only place that writes to a socket and takes only bytes the gate approved.
  A test scans the sources for any other way out (`SourceRules`).
- **While the flight controller reports armed, or before it has reported disarmed, the app sends it nothing**,
  not even its heartbeat.
- The app's MAVLink identity is system 254, not 255: the controller's link-loss failsafe listens to 255
  (`MAV_GCS_SYSID`), which is `fly_keys.py`. A heartbeat from this app can never keep that failsafe quiet.
- Every byte sent is written to a log (`<time> mav|http <host:port> <hex>`), which `q450-tool verify-log`
  decodes and checks.

Not measured yet: what a second TCP client does to the flight link (K15). Until it is, switch the app's
**Link** off (or quit it) before flying with `ground/fly_keys.py`.

### Flying from the app (stage A3, 2026-12-10): a second, separate permission

Everything above stays true for the read-only station (254). Flying is a second way through the same gate,
`OutboundGate.approve(flight:sequence:permit:)`, and it is closed unless a `FlightPermit` is on:

- **Off by default, never stored, no launch argument turns it on.** It is turned on by the pilot's click on
  "Take the controls" (Fly screen, Mac and, since A4, iPhone), for that one hold of the controls, and off again when they are
  given back. Only `Flight/FlightControl.swift` can turn it on (`SourceRules.theFlyPermissionIsUsedInFewPlaces`).
- **Refused while another ground program is on the bridge.** Before the permit goes on, the read-only link is
  closed and the bridge is asked who is connected (`/api/system/stats`): any other UDP client (port 14560 =
  `ground/fly_keys.py`) or TCP connection = the controls are not taken. While the controls are held and the
  motors are off, the bridge is asked again every 2 s; an **arm** command is built only with an answer younger
  than 6 s that shows this app alone. Everything that stops or lands is never held back by this.
- **Only what `fly_keys.py` sends can be built:** heartbeat (as station 255, like `fly_keys.py`), its six telemetry
  rates, five parameter reads, modes Stabilize / AltHold / Land, arm, disarm, forced disarm (STOP), RC override
  of the four sticks within the program's limits, and the release of the override. No forced arm, no other
  command, no parameter write, channels 5-8 never touched (`FlightGate` tests).
- Flight frames are logged as `fly` lines; `q450-tool verify-log` counts them and reports "UNDER THE FLY
  PERMISSION: ...". A log without them is still reported as read-only.
- The flight loop (`Flight/FlightLoop.swift`) and the link (`Flight/FlightDrone.swift`) are a line-by-line port
  of `fly()` and `Drone` of `ground/fly_keys.py`. `tools/make_flight_vectors.py` runs the real Python code on a
  virtual clock and records what it does (47 runs of the loop, 15 of the link); the Swift tests replay them and
  fail on the first difference. Re-record after any change to `fly_keys.py`.
- The app's flight link sends from UDP port 14561 (one entry in the bridge's list, next to 14560).
- **The window must be in front to take keys; when it is not, a flying aircraft lands.** Quitting the app while
  it flies = STOP first (as Ctrl-C in `fly_keys.py`). STOP is a button on every screen while the controls are held.
- iPhone (stage A4.3, D68): height hold and dry run only, two spring-back sticks and Arm / Take off / Land / STOP;
  the app leaving the front (Home, lock, Control Center, a call, quitting) = LAND. Flown in the iOS Simulator
  against SITL (`build/evidence/a4/ios-sitl/SUMMARY.md`), not yet on the phone (K27).
- **Direct control (0.3.0, B29 / D75):** on both screens ArduCopter ALT_HOLD holds height, level and heading; the
  app only asks for shaped movement (`Flight/StickShaper.swift`) and a released stick sends 1500. In flight
  `Flight/FlightMonitor.swift` lands or stops on failing sensors and shows warnings; `Flights/MotorBalance.swift`
  and `Flight/RestCheck.swift` (calibration advisor, read-only) are on the Flights and Fly screens. Stabilize is on
  no screen. The ported fly_keys.py height loop is kept behind `FlightSettings.direct = false` for the replay
  tests. SITL scenario: `q450-tool sitl --only direct`; results `../docs/AERODECK_DIRECT_CONTROL.md`.
- The bridge keeps an address on its list after the program behind it has gone. The app takes its own read-only
  entry off when it quits; after `fly_keys.py`, a killed app or a second copy of the app the controls are refused
  until the aircraft has been switched off and on (D59, K23).
- **State 2026-12-10: 78 of 78 simulator checks. Belal's first real try: dry run as expected; the real flight, in
  Stabilize with j = 50 %, went into the ceiling (D60). Since D75 (B29) no screen offers Stabilize; the screens fly
  direct in ALT_HOLD.**
- **State 2026-12-11: 0.4.0 (5)** after the first real hover (B32): ceiling by the height asked for (D79), motor
  outputs in motor order (D80), flight review and replay (D81), app ceiling and controller fence apart (D82);
  233 tests, SITL `--only ceiling` 8 of 8. Then 0.4.1 (6): the no-lift cut only before lift-off is seen
  (K42, D83) and a gentler indoor lean (S1, D84); 237 tests. Then 0.4.2 (7): the lift-off is seen only with a real
  climb and a hit or fall re-arms the no-lift cut (D86, also in `ground/fly_keys.py`), and the controller's own height
  estimate is shown and logged when DEV_OPTIONS is 2 (K43, D87; no rule uses it); 244 tests (41 suites). SITL scenarios
  added: `--only estimate` (height sources, `tools/height_sources.py`), `--only fall`, `--only smooth` (S1-S4,
  `tools/smooth_summary.py`). Then 0.4.3 (8): a low height reading or a tilt alone is no longer taken for the floor;
  the floor cuts also need a descent that has just stopped with an impact or a landing, and the tilt note gives the
  angle that tripped it (D89, K47); 245 tests (41 suites), SITL `--only direct,ceiling,fall` 39 of 39. The copy for
  Belal is `dist/AeroDeck.app`, 0.4.3 (8); his iPhone 17 Pro has 0.4.1 (6) (K46 done, 0.4.3 is K48). Previous Mac
  copies are in `dist/old (before 0.4.3, D89)`, `dist/old (before 0.4.2, D86 D87)`,
  `dist/old (before 0.4.1, K42 S1)` and `dist/old (before 0.4.0, D79-D81)` (steps: `../docs/APP_PLAN.md` section 8;
  details `../docs/AERODECK_REAL_FLIGHT.md`).

## Layout

| Path | What |
|---|---|
| `Q450Core/` | Swift package: MAVLink 2 framing and checksum, the eight decoded messages, the outbound gate, TCP channel, finder, session, telemetry state, link statistics |
| `Q450Core/Sources/Q450Fake/` | Fake aircraft on localhost (MAVLink TCP + the bridge's info page); not linked into the app |
| `Q450Core/Sources/Q450Core/Flight/` | Stage A3: flight loop, flight link, settings and keys, taking and giving back the controls |
| `Q450Core/Sources/q450-tool/` | Command line: `fake`, `watch`, `relay`, `sitl`, `verify-log`, `verify-capture` |
| `Q450Core/Tests/` | Unit tests; `Vectors/vectors.json` is produced by the Python tools |
| `Q450Cockpit/` | The SwiftUI app AeroDeck (macOS 14+, iOS 17+); `Brand.swift` and `Views/BrandScreens.swift` hold the brand |
| `Brand/` | AeroDeck brand kit: logo SVG/PDF/PNG, icons, the generator `make_brand.swift` that also writes the asset catalog |
| `project.yml` | XcodeGen input; `Q450Cockpit.xcodeproj` is generated from it |
| `tools/` | Vector generator, screenshot and rehearsal scripts |
| `build/` | Build products, screenshots (`shots/`), evidence (`evidence/`); can be deleted |
| `dist/` | A fixed copy of the Mac app for Belal (a rebuild does not replace it) |

## Build and test

```bash
cd app
xcodegen generate                      # only after editing project.yml (XcodeGen 2.45.4)
xcodebuild test  -project Q450Cockpit.xcodeproj -scheme Q450Cockpit -destination 'platform=macOS' -derivedDataPath build/DerivedData
xcodebuild build -project Q450Cockpit.xcodeproj -scheme Q450Cockpit -destination 'platform=macOS' -derivedDataPath build/DerivedData
xcodebuild build -project Q450Cockpit.xcodeproj -scheme Q450Cockpit -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData
(cd Q450Core && swift test)            # the same tests without Xcode
```

The Mac build is sandboxed (outgoing connections only) and signed to run locally; no Apple account is used.
Installing on Belal's iPhone (D72; Xcode signed in to his account, phone connected and unlocked). The team is
given on the command line only, `project.yml` keeps none:

```bash
xcodebuild -project Q450Cockpit.xcodeproj -scheme Q450Cockpit -configuration Debug -destination 'id=<iPhone UDID>' -derivedDataPath build/dd-device -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=<team-id> build
xcrun devicectl device install app --device <iPhone UDID> build/dd-device/Build/Products/Debug-iphoneos/AeroDeck.app
```

`xcrun devicectl list devices` gives the UDID.

The byte vectors come from the project's own Python tools, so the Swift code is compared with what already
flies the aircraft:

```bash
PYTHONDONTWRITEBYTECODE=1 python3 -B tools/make_vectors.py   # uses firmware/tools/mav_params.py and ground/fly_keys.py
```

`tools/make_flight_vectors.py` (stage A3) records `ground/fly_keys.py` itself for the flight tests:

```bash
PYTHONDONTWRITEBYTECODE=1 python3 -B tools/make_flight_vectors.py   # 62 recordings into Q450Core/Tests/Q450CoreTests/Vectors/flight/
```

## Run

Opened normally, the app looks for the real aircraft: `dronebridge.local` and the last address it was seen at,
confirmed through the bridge's info page, then MAVLink on TCP 5760. The first run asks for Local Network access
and for notifications.

Demo, with no aircraft and no network:

```bash
Q450Core/.build/debug/q450-tool fake --scenario bench        # or hover, flaky; ports 15760 / 18080
open "build/DerivedData/Build/Products/Debug/AeroDeck.app" --args -demoMAVLinkPort 15760 -demoHTTPPort 18080
```

Launch arguments: `-demoMAVLinkPort N -demoHTTPPort N [-demoHost H]` (fake aircraft), `-welcome show|skip`
(the welcome appears once on a new install and never against the fake aircraft), `-notifications off`,
`-linkEnabled YES|NO`, and for pictures `-colorScheme light|dark`, `-startAt bottom`, `-snapshotAfter S` (Mac);
Debug builds only: `-brandPreview welcome|about` (Mac: that screen as the window's content), `-showAbout YES` (iPhone).

The **Link** switch stops looking and closes the connection; it stays off until switched on again.

### Flying the simulated aircraft (ArduPilot SITL, stage A3.3)

SITL is ArduCopter 4.7.3 itself, built for this Mac in `~/ardupilot` (outside the project; on Xcode 27 it links
only with `LDFLAGS="-Wl,-no_fixup_chains" ./waf configure --board sitl && ./waf copter`).

```bash
tools/sitl_run.sh nogps                 # terminal 1: SITL with the aircraft's failsafe settings; "gps" = with a GPS fix
Q450Core/.build/debug/q450-tool sitl --out build/evidence/a33/nogps --gps off    # terminal 2: all scripted flights, about 5 min
```

`q450-tool sitl` flies the app's own code (read-only session, fly permission, flight loop) through a stand-in
for the bridge and checks what the simulated aircraft really did (read behind the bridge, also while the link
is cut). Evidence per run: `transcript.txt`, `truth.csv` (10 lines a second), `verdict.txt`, the CSV flight logs,
the outbound log.

The app's window against SITL:

```bash
Q450Core/.build/debug/q450-tool relay                    # the stand-in bridge alone (after sitl_run.sh); kill -USR1 cuts the link
open "build/DerivedData/Build/Products/Debug/AeroDeck.app" --args -demoMAVLinkPort 15761 -demoHTTPPort 18081 -demoUDPPort 14551 -screen fly
```

Debug builds only, and only with a simulator on this Mac: `-demoPilot "take; until flying; key a; ..."` plays the
pilot (`Q450Cockpit/DemoPilot.swift`), for pictures and unattended checks.

## Files the app writes

In `Application Support/Q450Cockpit/` (Mac: inside `~/Library/Containers/dev.q450p1.cockpit/Data/Library/`):

- `outbound/outbound-<date>.log`: every byte sent. Check with `q450-tool verify-log FILE...` (exit code 1 on
  anything outside the whitelist).
- `appearances.csv`: when the aircraft was found, by which route, after how many seconds of looking, and how
  long the flight controller had been running (its own clock, so the time since power-up). This is the
  measurement for "found within 30 s of power-up".
- `fly-logs/<date>_<time>[_dry].csv`: one file per hold of the controls, in the columns of `ground/fly_keys.py`;
  a file with an armed stretch is also shown on the Flights screen.
- The demo uses `outbound-demo/`, `fly-logs-demo/` and `appearances-demo.csv`, and its own "last address".

## Tools

| Command | Use |
|---|---|
| `q450-tool fake [--scenario bench\|hover\|flaky\|flight] [--udp-port N] [--capture FILE] [--seconds S]` | fake aircraft (TCP, UDP, HTTP, parameters, 3 on-board logs); `--capture` stores every byte it receives |
| `q450-tool watch --mav-port N --http-port N [--seconds S] [--log-dir DIR] [--quiet]` | the app's session without a window |
| `q450-tool watch --real [--host IP] [--transport automatic\|udp\|tcp] [--params] [--logs] [--download ID FILE] [--report]` | the same against the real aircraft, read only; refuses while `fly_keys.py` runs; `--report` prints every reading |
| `q450-tool relay [--upstream 5760]` | stand-in bridge in front of SITL for the app's demo mode (ports 15761 / 18081 / UDP 14551) |
| `q450-tool sitl --out DIR [--only flight,stop,linkcut,focus,maxtime,stabilize,dry,groundcut,intruder,quit,tcp] [--gps on\|off]` | stage A3.3: scripted flights of the app's code against SITL; exit code 1 on a failed check |
| `tools/sitl_run.sh [nogps\|gps]` | starts SITL outside the project with the aircraft's failsafe settings |
| `q450-tool verify-log FILE...` / `verify-capture FILE...` | audit of an outbound log / of bytes captured on the other side |
| `tools/sim_shot.sh NAME SCENARIO light\|dark [args]` | screenshot in the iOS Simulator (device id in `build/sim-udid.txt`) |
| `tools/mac_shot.sh NAME SCENARIO WIDTH HEIGHT [args]` | picture of the Mac window without bringing it to the front; refuses to run while `fly_keys.py` is running |
| `tools/power_cycles.sh [N]` | rehearsal of "N power-ups, found N times" against the fake |

## Screens (stages A2 and A3)

Fly (stage A3, `Q450Cockpit/Views/FlyView.swift`; picture `build/shots/a3-*.png`), and
Cockpit, Motors, Systems, Flights & logs, Connection, Parameters: a sidebar on the Mac, tabs on the iPhone
(`-screen motors` etc. opens one at launch). Bridge settings: `Q450Core/Sources/Q450Core/Setup/BridgeSetup.swift`;
flights: `Flights/FlightRecord.swift`, `Flights/FlightRecorder.swift`. Pictures: `build/shots/a2-*.png`.

## Known limits of stage A1

- Text is English only. No app icon.
- On the iPhone the app looks only while it is open; a notification with the app closed belongs to stage A5.
- The finder uses the name and the last address only: no network scan, no Bonjour service browsing.
- Late joiners miss the controller's boot messages; pre-arm reasons are repeated by the controller every 30 s.
