# Q450-P1 - the ground app (plan; alternative A picked; stages A1 and A2 built in `app/`, A2 read on the real aircraft disarmed)

Belal's request of 2026-12-10 (B16): one program of our own, on the Mac and on the iPhone, only for
this aircraft. The aircraft shows up in it by itself as soon as it is on a network; the app can put
the aircraft on any Wi-Fi network; later a direct phone-to-aircraft link; settings. Built so
far: stages A0 and A1 (finder and a cockpit that only reads). **Picked on 2026-12-10: alternative A (B17).
Stage A1 was built the same day in `app/` (how to build, run and check it: `app/README.md`; decisions
D39-D43). Next: Belal's pick of name and look, the run against the real aircraft, then stage A2.**

## 1. The idea

The screens are the easy part; the link is the product. So the app is built around one rule:
**the pilot never types an address.** The aircraft is always reachable in one of three ways and the
app tries them in this order, by itself:

| # | Situation | How the aircraft is reached | State |
|---|---|---|---|
| 1 | Same Wi-Fi as the Mac / iPhone | The bridge announces its name by mDNS (`dronebridge.local`); the app listens and shows "aircraft online" within seconds | The announcement works today (read 2026-12-10); `ground/find_drone.py` already uses it on the Mac |
| 2 | No known Wi-Fi (field, new place) | The bridge opens its own access point; the iPhone joins it from inside the app: direct link, no router. From there the app can hand the bridge a new network | Access-point mode exists in DroneBridge; the automatic switch to it when the saved network is missing is **not verified** |
| 3 | Out of Wi-Fi range (later, K16) | Raspberry Pi 4 + 4G modem on a private VPN (Tailscale, already used for Belal's server): the same name from anywhere, plus a push message "aircraft online" through his server | Planned with the 4G stage; nothing built |

Read from the bridge on 2026-12-10 (field names of its settings page, no values): `ssid`, `wifi_pass`,
`esp32_mode`, `wifi_hostname`, `ap_ip`, `ip_sta` / `ip_sta_gw` / `ip_sta_netmsk` (fixed address in
client mode, empty now), `udp_client_ip` / `udp_client_port` (a UDP target, empty now). So Wi-Fi
setup and a fixed address are settings of the firmware that is already on the aircraft: no new
firmware is needed for stages 1 and 2. Writing these settings from an app is **not tested**.

One core, two shells: a small MAVLink 2 core (heartbeat, telemetry, parameters, commands, RC
override: what `ground/fly_keys.py` does today in about 100 lines) plus the flight limits, shared by
the Mac and the iPhone screens. Only one device may hold the controls at a time; the other one watches.

## 2. Safety rules the app inherits (not open for redesign)

- The flight controller's own failsafes stay the last line: no commands for about 1 s = its radio failsafe, which
  with today's `FS_THR_ENABLE 1` (D58) is RTL when it has a GPS fix and a home and LAND otherwise (the Indoor
  settings, D65, make it LAND always); low battery = it lands. The app going to the background, a phone call or a locked screen must end in
  that landing: tested on the tether before any free flight.
- Every limit of `fly_keys.py` (ceiling, time limit, tilt stop, touchdown cut, lift-off abort) moves
  into the core unchanged, with the same fake-controller tests and ArduPilot SITL before motors.
- One STOP control, always on screen, that nothing else can trigger by mistake (B10).
- First releases are read-only: they cannot arm. Each stage that powers motors repeats the ladder:
  fake controller, no propellers, tether, free indoors.
- Wi-Fi passwords live in the Keychain of the device, never in files, Git, logs or chat.

## 3. Alternatives (picked: A, 2026-12-10)

| | A. Native app, Mac + iPhone (**recommended**) | B. Web app served from the Mac | C. Web page served by the aircraft |
|---|---|---|---|
| What it is | One Xcode project (SwiftUI) built for macOS and iOS | A page in the browser; a small relay on the Mac turns MAVLink into WebSocket | Our own firmware on the ESP32 serves the page and a WebSocket |
| Aircraft shows up by itself | Yes: the system's Bonjour browser, plus a notification | Only on the Mac (the relay finds it); the phone must know the Mac | No: a browser cannot search the network; the name must be typed |
| Put the aircraft on a Wi-Fi from the phone | Yes: the app can join the aircraft's access point itself and write the settings | No: a browser cannot switch Wi-Fi; done by hand in iOS Settings | By hand: join its access point, open its page |
| Direct phone-to-aircraft link | Yes | No (needs the Mac in between) | Yes |
| Works with the phone alone, outdoors | Yes | No | Yes |
| Gamepad, video later, Bluetooth setup later | Yes (system frameworks) | Partly (no Bluetooth in iPhone browsers; page sleeps in the background) | Partly, and only over plain http |
| Cost and risk | Needs Xcode builds; an Apple Developer account for TestFlight (a free account installs for 7 days) | Fastest to a first screen: reuses the Python code | Replaces DroneBridge on the flight link with untested firmware: highest risk |

Why A: every item of the request (announce, join any Wi-Fi from the app, direct link) needs
something a browser is not allowed to do on an iPhone: open TCP/UDP sockets, browse the local
network, join a Wi-Fi network. B is a good dashboard for the Mac but not a phone app; C moves the
risk into the flight link itself. Inside A, SwiftUI is preferred over Flutter because the networking,
hotspot, gamepad and video parts are system frameworks instead of plugins; Flutter is the choice
only if an Android phone must be supported.

## 4. Stages (for alternative A; each ends with its own acceptance test)

| Stage | Result for Belal | Acceptance |
|---|---|---|
| A0 (done 2026-12-10) | `fly_keys.py` finds the aircraft itself; `find_drone.py --wait` announces it on the Mac | found 3 ways on the real aircraft; see `ground/README.md` |
| A1 Finder + cockpit, read-only (built 2026-12-10 in `app/`; **acceptance on the real aircraft open**) | App on Mac and iPhone: the aircraft appears by itself with a notification; battery, height, attitude, mode, pre-arm messages, link quality | 10 power-ups found 10 times, each within 30 s; a capture shows that no command is sent. **Measured 2026-12-10 on the fake aircraft only:** 10 of 10 found (`app/tools/power_cycles.sh`); the app's log and the bytes captured on the other side hold only its heartbeat and the message-interval requests, none while armed (`app/build/evidence/`); `xcodebuild test`: 52 tests pass. **Not measured:** the real aircraft (the app has never been connected to it), the Mac notification, the iPhone itself. |
| A2 Networks | Saved networks (home, phone hotspot, field) and "direct"; the app writes the Wi-Fi settings to the bridge; a fixed address where the router allows it | aircraft moved between two networks and direct mode from the phone alone, 5 of 5; wrong password recovers without a cable |
| A3 Fly | Arm, take off, height, move, turn, land, STOP: Mac first (keyboard, gamepad), then iPhone | every limit proven on the fake controller and SITL, then no propellers, then tether |
| A4 Settings and care | Level trim, calibrations, parameter backup, flight log with consumption per flight | values read back from the controller after each change |
| A5 Away from Wi-Fi (with K16) | Same app over 4G and VPN, live video, "aircraft online" push | separate plan with the Pi stage |

## 5. To verify before relying on it

- DroneBridge: does it fall back to its access point when the saved network is absent, and after how long?
- DroneBridge: does a settings write over its API change Wi-Fi mode and credentials and survive a restart?
- UDP instead of TCP for the control stream (the 2 s stall of K15 and the 0.24 s telemetry bursts may
  come from TCP): supported by the bridge's `udp_client_*` fields, not measured.
- iOS: local-network permission and joining an access point from an app (`NEHotspotConfiguration`)
  on Belal's iPhone and iOS version.
- Bluetooth setup (finding the aircraft with no Wi-Fi at all) would need our own ESP32 firmware:
  only if stage A2 shows that the access-point route is not enough.
- Stage A1 on the real aircraft (2026-12-10: never connected): the 10 power-ups, with the times from the app's
  `appearances.csv`; the Local Network question on the Mac and on the iPhone; whether the name
  `dronebridge.local` resolves from the iPhone.
- A second program on the bridge's TCP port while `fly_keys.py` flies (K15): not measured. Until it is, the
  app's Link switch is off, or the app closed, during a flight from the keyboard.

## 6. Open for Belal

1. ~~Alternative A, B or C.~~ A (B17).
2. Name and look of the app (identity: alternatives are shown before anything is drawn). Shown 2026-12-10:
   names `Q450 Cockpit` (working title) / `Almita Air` / a bird name such as `Nawras`; looks neutral /
   instrument / Almita red on the real screen (`app/build/shots/looks.png`, all experimental). No pick yet.
3. Whether an Apple Developer account is available for TestFlight on the iPhone. Asked 2026-12-10: install on the
   iPhone now, and with which signing identity of this Mac. Answered later: installed with his own team (D72).

## 7. Stage A2 as built (2026-12-10, Belal's message: connection choices, bridge set up for the app, every reading)

| Screen (Mac sidebar / iPhone tabs) | What it shows or does |
|---|---|
| Cockpit | as A1, plus the transport in use |
| Motors | the four motors seen from above (M3 front left, M1 front right, M2 rear left, M4 rear right), command in µs and %, direction; RPM/current/temperature only with telemetry ESCs (D48) |
| Systems | firmware, build, load, memory, sensors' health, battery and 5 V rail, GPS/EKF, barometer, raw IMU, vibration, RC input or "no receiver", bridge statistics |
| Flights & logs | flights recorded by the app and imported `fly_keys.py` CSV logs (chart of height and battery, link gaps, motor balance, messages); on-board logs listed and downloaded while disarmed |
| Connection | state, address, route, UDP/TCP (Automatic by default), search / own network / fixed address; bridge settings (masked), 128-byte packets, switch to the aircraft's own network and back (D44-D47); the ways to link |
| Parameters | every flight-controller parameter, read only, with a filter |

Ways to link, as studied: (1) home Wi-Fi, now; (2) **direct, aircraft's own network: recommended for the field**, built (D47), not yet switched on the real aircraft; (3) iPhone Personal Hotspot as the bridge's network: later, needs no code beyond a saved network; (4) ESP-NOW long range with a second ESP32 on the Mac's USB: later, the advanced option; (5) the Mac making a network itself: not possible from an app on macOS. Wi-Fi is never the only safety link: the controller's own failsafes (link loss = land) stay as they are.

**Measured on the real aircraft, disarmed (2026-12-10 13:05-13:13):** TCP and UDP both read everything (ArduCopter 4.7.3, 1104 parameters reported, 8 on-board logs, 0 frames lost of 2,444 / 2,089), outbound logs clean; packet size 576 -> 128 changed the bursts from 0.150 s to 0.035 s median (D46). **Not measured:** the direct-network switch on the real bridge, a log download from the real card, a flight recorded by the app, the iPhone itself (Simulator only).

## 8. Stage A3 - flying from the app (picks in B20; A3.0-A3.3 built 2026-12-10, never run on the real aircraft)

Belal asked to start A3 on 2026-12-10.

| Step | Result | Acceptance |
|---|---|---|
| A3.0 | Flight core in `Q450Core`: the loop of `ground/fly_keys.py` (20 Hz RC override, Stabilize and ALT_HOLD, the same keys) and **every one of its stops unchanged**: tilt cut, lost link = land (B19), battery, time limit, ceiling, touchdown cut, no-lift cut, motor-over-limit landing, `--payload` rules (B18), b = the only motor cut (B10) | the `sim_*` scenarios of `fly_keys.py` rewritten as Swift tests give the same results; a test proves no key but b cuts the motors |
| A3.1 | The outbound gate gets a second, separate permission "fly", off by default, on only after the pilot turns it on for this session; it refuses while another ground program is on the bridge (the bridge's UDP list or TCP count shows `fly_keys.py`) | gate tests: every command refused without "fly", arm refused with another program on the bridge |
| A3.2 | Mac: a Fly screen with the same key list as `fly_keys.py` (Latin and Arabic layout), a STOP button always on screen, the status line, the log in the same CSV columns (so the Flights screen reads it) | the app's window must be in front to take keys; losing focus = landing |
| A3.3 | ArduPilot SITL 4.7.3 (if allowed): the app flies the simulated quad: take off, hold, move, turn, land, STOP, link cut | every stop fires in SITL as in the tests |
| A3.4 | Real aircraft, **propellers off** (Belal): arm, throttle, disarm, STOP; then the tether; then free indoors | Belal's runs; failsafe named before each |
| A3.5 | Later: gamepad (proportional sticks), then iPhone (the iPhone was done in A4.3) | separate acceptance |

Answered 2026-12-10 (B20): port of `fly_keys.py`, Mac keyboard first; ArduPilot SITL 4.7.3 may be downloaded and built;
A3 is built in its own session.

### State after the A3 session (2026-12-10; decisions D53-D59, B21)

| Step | State | Proof |
|---|---|---|
| A3.0 | built, tested | 62 recordings of the real `fly_keys.py` replayed by the Swift port without a difference (D53); `swift test`: 130 tests pass |
| A3.1 | built, tested | `FlightGate` and `SourceRules` tests; in the simulator 0 arm commands while another program is on the bridge (D54) |
| A3.2 | built, tested against the simulator only | the real Mac window flown by posted key events: take-off, arrows, turn, l, STOP button, window not in front, Cmd-Q, Ctrl-C (D56, pictures `app/build/shots/a3-live-*.png`). Not tried by a hand on the keyboard, not with the Arabic layout on a real key press (key map tests only) |
| A3.3 | done | 78 of 78 checks without GPS, 8 of 8 for a link cut on the ground (D57). With a GPS fix: not measured (D58) |
| A3.4 | **Belal's; first try 2026-12-10 crashed (D60)** | dry run on the real aircraft as expected (arm, 15 %, l, b); real flight in Stabilize with j = 50 % hit the ceiling, b, fall, bottom plate broken again. Screen changed (D61). Next try after the new plate and a damage check |
| A3.5 | not started | |

Until Belal's first try (D60) nothing of the flying path had run on the real aircraft or the real bridge; the A3 session
itself sent it no arm, mode or stick command.

### A3.4 - steps for Belal

Failsafes, named first: (1) **b or the red STOP button**: motors off at once, it drops; (2) **l**: lands; (3) the window not in
front, the app quitting, the time limit: it lands or stops by itself; (4) link lost for 1 s: the controller's own failsafe,
with today's `FS_THR_ENABLE 1` RTL when it has a GPS fix and a home (it climbs towards `RTL_ALT_M`, also indoors near a
window; D58), otherwise LAND (holds about 4 s, then comes down); (5) **the battery plug** stops everything
whatever the Mac does.

1. On the Mac quit `fly_keys.py` (q), QGroundControl and every open copy of the app. Switch the aircraft off and on (the
   bridge forgets its list of addresses). Join the Mac to `Q450-P1`.
2. Open `app/dist/AeroDeck.app` once (the same app under its new name, D70). Wait until the Cockpit shows the aircraft, disarmed, with its voltage.
3. Fly screen, **Dry run ticked** (15 %): "Take the controls". Expected in about 5 s: orange bar "Controls held · motors off",
   "Link: UDP 14550". "controls NOT taken: another ground program is on the bridge": step 1 again.
4. Aircraft on the ground in the flying place, nobody within 3 m: **a** (motors turn slowly), then **b**: they must stop at
   once. Once more **a**, then the red STOP button. This is the first arm and the first stop the app sends to this aircraft.
5. Only if step 4 did both: "Give the controls back", choose **"Fly · height hold"** (ceiling 1.2 m, take-off height 0.6 m:
   the settings of the 2026-12-09 hover), read the line under "Take the controls", then "Take the controls", **a**, **j**.
   Land with **l**. Keep the window in front and a finger on **b**. "Fly · Stabilize" has no height limit: not indoors
   (2026-12-10: Stabilize with j = 50 % went into the ceiling, D60; the screen was changed after it, D61).
6. Afterwards: "Give the controls back"; the flight is on the Flights screen and in `fly-logs/`.

Recommended before step 5 and not done: propellers off for step 4 (the project's bench rule), the new bottom plate (K18),
K15 (link stalls: the app flies over UDP with 128-byte packets, never flown).

## 9. Stage A4 - safety, iPhone flying, analytics (Belal's brief `docs/BRIEF_APP_A4.md`, 2026-12-10)

The app is now **AeroDeck** (D70); the build product is `AeroDeck.app` (bundle id, data folder and Keychain service unchanged).

Order by his priorities (safety, link stability, iPhone): A4.1 safety core, A4.2 bridge recovery, A4.3 iPhone flying,
A4.4 analytics, A4.5 verification. Everything runs against the fake controller and ArduPilot SITL first; the real
bridge and controller are not changed by this work. The app writes controller parameters only when the pilot presses
"Apply safety settings" and confirms, while the controller reports disarmed (D65). Gamepad control is dropped (B22).

### 9.1 What ArduCopter 4.7.3 really does (read in `~/ardupilot`, tag Copter-4.7.3, same as the aircraft)

- **Link loss.** With no receiver, the *radio* failsafe fires about 1 s after the last RC override while armed
  (`RC_FS_TIMEOUT`, radio.cpp:109-132) and does what `FS_THR_ENABLE` says (1 RTL, 3 LAND). RTL without home or a
  position becomes LAND, which holds height 4 s before it descends (events.cpp:386-399, config.h:327). The *ground-station* failsafe comes 5 s later
  (`FS_GCS_TIMEOUT`); with `FS_OPTIONS` bit 4 (default 16) it does nothing in Stabilize / AltHold, but it does turn an
  RTL into LAND when `FS_GCS_ENABLE` is 5. `RC_OVERRIDE_TIME` only expires the override values.
- **So on the aircraft today** (`FS_THR_ENABLE 1`, `FS_GCS_ENABLE 5`, no fence): a link loss while the controller has a
  position (GPS fix, also near a window) gives RTL at 1 s, a climb towards `RTL_ALT_M` 15 m, and LAND at 5 s: up to
  about 4 s of climbing **indoors**. Near home the return height is capped by the cone rule (3 x the distance from home,
  never under the present height; mode_rtl.cpp:546-555): in SITL 2.0 m next to the launch point, but 3 m away it is 9 m. Without a position it is LAND at 1 s, descending after the 4 s pause (seen in SITL, D58). This is K22; the Indoor profile below ends it.
- **Altitude fence.** `FENCE_TYPE 1` (maximum altitude only) arms without GPS; `FENCE_AUTOENABLE` must stay 0
  (AC_Fence.cpp:508-537). Height above home, or the barometer zeroed at arming when there is no home
  (AP_AHRS.cpp:1968-1991). In **AltHold** the controller stops the climb at `FENCE_ALT_MAX - FENCE_MARGIN` and pushes
  down at up to 0.75 m/s above it (AC_Avoid.cpp:434-513, `AVOID_ENABLE` bit 0, default on): a real ceiling inside the
  controller. Above `FENCE_ALT_MAX` it switches to RTL, or LAND without a position (fence.cpp:72-80). **Stabilize has no
  climb stop** (mode_stabilize.cpp has no avoidance call): only the mode change after the breach, with the aircraft's
  momentum and the barometer's error. The fence is therefore never a guaranteed ceiling in Stabilize.
  `FENCE_MARGIN` default 2 m (code accepts any value >= 0 with span > 2 x margin, AC_Fence.cpp:553-571).
  RTL's return height is capped at `FENCE_ALT_MAX - FENCE_MARGIN` (mode_rtl.cpp:560-576).
- **Height indoors.** The barometer is the only height sensor; prop wash and ground effect move it by tenths of a metre.
  The firmware of this board (1 MB flash) has **no proximity / upward sensor support** (AP_Proximity_config.h:7-8), and
  its only rangefinder drivers are Benewake TF02 / TF03 / TFmini / TFmini-Plus (minimize_fpv_osd.inc:37-41). The part to
  buy for exact height indoors: a **downward Benewake TFmini-S or TFmini Plus** on a free UART (`RNGFND1_TYPE` Benewake
  serial, `RNGFND1_ORIENT 25`); AltHold then tracks the floor (`SURFTRAK_MODE 1`) and the EKF can take its height
  (`EK3_SRC1_POSZ 2` or `EK3_RNG_USE_HGT`), with the fence on EKF height (`FENCE_ALT_MAX_TP 2`). A ceiling sensor
  (upward) would need a custom firmware build (K17 has the same limit). Not bought, not wired: Belal's choice.

### 9.2 Bridge clients (K23) - the real cause

DroneBridge 2.4.1 puts every address that sends it UDP (or that a program registers through its web API) on its list
and sends the telemetry to all of them until it restarts; it never drops an entry and can only clear the whole list.
UDP has no connection, so the list alone cannot tell a running program from one that ended. Every ground program that
ends without clearing it (killed or crashed app, `fly_keys.py` while others were listed, a phone leaving the Wi-Fi,
each launch of the read-only link from a new port) leaves its entry, and the app refuses the controls while any other
entry is listed, because a running program could send stick commands at the same time.

Fix (D63): an entry with this device's own address is tested here - if its UDP port can be taken on this device, the
program has ended; if not, one is running and the controls are refused, naming it. Every other entry is tested by
clearing the list and watching it for 3 s: a running ground program sends at least one heartbeat a second and is back
on the list; an ended one is not. Clearing happens only when a fresh heartbeat says disarmed (bridge settings and
restarts already refuse while armed, `BridgeSetup`). Automatic at "Take the controls"; a "Clear Bridge Clients" button
in the connection settings does the same on demand.

### 9.3 Steps and acceptance

| Step | Content | Accepted when |
|---|---|---|
| A4.1 | Indoor / Outdoor profiles (maximum altitude, take-off height, link-loss action, return height); controller safety settings read, compared, written on confirmation (whitelist of 9 names); pre-flight checklist: automatic checks (link, controller, pre-arm, sensors, EKF, battery, mode, failsafe, fence, GPS for RTL, bridge), manual checks, pilot declaration; critical items cannot be overridden | unit tests per check; SITL: settings written and read back, link cut gives LAND indoors and RTL outdoors with a fix, AltHold stops at fence minus margin; screenshots of the checklist on the Mac |
| A4.2 | Bridge recovery as in 9.2; Clear Bridge Clients button | tests with real sockets and the fake bridge (done: 4 of 4); app against the relay with an old entry: controls taken; with a running program: refused by name |
| A4.3 | iPhone: Fly screen for touch (height hold and dry run only; two spring-back sticks; arm, take off, land, STOP); app inactive / background / locked / call / quit = LAND at once, sticks stop; screen kept awake; refuses while another program flies | SITL through the iOS Simulator: take-off, sticks, land, each lifecycle case ends in LAND; link cut, reconnect without re-arm |
| A4.4 | Flights & Logs: charts per flight (height, throttle, attitude, battery, link, motors, vibration), one event timeline (modes, warnings, notes, link gaps), duration and battery use, two flights side by side, report export | the two real flights of 2026-12-10 and SITL flights shown; report file opens |
| A4.5 | SITL scenarios for link loss and return, conflicting commands, D50 / D51 no-replay; full `swift test`; Mac and iOS builds; ground-test steps (no propellers) for Belal | all green; numbers recorded in `app/build/evidence/a4/` |

### 9.4 Decided alone (experimental until Belal confirms)

- Default limits: Indoor maximum altitude 1.7 m (height hold stops at 1.2 m, `FENCE_MARGIN` 0.5 m), take-off 0.6 m,
  link loss LAND (fixed). Outdoor 30 m (stops at 28 m, margin 2 m), take-off 1.5 m, link loss LAND by default; RTL only
  after the GPS has been seen to work, return height 15 m. Outdoor ceilings above 2 m change the `--ceil` limit of
  fly_keys.py (2 m) for the app only.
- The iPhone offers height hold and dry run, not Stabilize (no spring-back throttle on glass).
- The declaration is in English, the language of the app's screens.
- iPhone sticks (D68): full roll / pitch = the arrow key's 6 deg, full yaw = the yaw key's rate, the left stick's
  vertical moves the height-hold target at 0.4 m/s between 0.3 m and the ceiling; a reading counts for 0.3 s.
- Clearing the bridge's list at "Take the controls" accepts the disarmed heartbeat heard up to 10 s before (D69).
- Flights & Logs report: Markdown for people and CSV for spreadsheets (no PDF yet).
- The checklist rates "PreArm: RC not found" / "Radio failsafe on" / "GCS failsafe on" alone as a warning (D71): the aircraft has no receiver and says it until
  the app's first stick command; any other pre-arm reason in the same report blocks, and the controller checks again at arming.

### 9.5 Open for Belal

1. Whether to buy a downward rangefinder (TFmini-S / TFmini Plus) for exact height indoors.
2. Apple signing for the iPhone (section 6 item 3): answered, installed on his iPhone 17 Pro (D72); not launched yet.
3. When the code is ready: his yes, on the aircraft, to "Apply safety settings" for the Indoor profile.

### 9.6 Evidence (SITL and tests, 2026-12-10)

ArduPilot SITL Copter-4.7.3 (`-w`, fresh memory each run) behind the stand-in bridge (`q450-tool sitl`), the app's own
code (`AircraftSession`, `FlightControl`) doing the work; files in `app/build/evidence/a4/` (`run_a4_sitl.sh` runs them).

| What | Result | File |
|---|---|---|
| Indoor settings written and read back (8 values), permit closed after | pass, every run; the original values written back at the end (`restore`) | `sitl-nogps-run2/` (indoor 10/10), `sitl-gps/` |
| AltHold climb with the app's target over the fence (target 1.9 m, fence 1.7 m, margin 0.5 m) | stops at 1.22 m without GPS, 1.21 m with GPS (controller ceiling = 1.2 m) | same |
| Link cut indoors | LAND 1.0 s after the cut, with and without GPS (never RTL); landed and disarmed 5.8-5.9 s later | same |
| Outdoor RTL settings (fence 10 m, RTL_ALT 5 m) and link cut with a fix | RTL 1.0 s after the cut; near home RTL climbed only 1.0 m (1.0 -> 2.0 m) and held 5 s: the cone rule `min(RTL_ALT, max(distance x RTL_CONE_SLOPE, height + RTL_CLIMB_MIN))` (mode_rtl.cpp:546-555) then `RTL_LOIT_TIME`; the app's LAND took over when the link came back | `sitl-gps/` |
| Stabilize over the fence (FENCE_ACTION 2) | LAND at 1.82-2.03 m, but the climb carries on: highest 4.30 m at 55 % throttle (2.60 m over) and 6.54-6.78 m at 63 % (4.8-5.1 m over). Indoors Stabilize must stay under the app's throttle limit; height hold is the indoor mode | `sitl-nogps-fence/`, `sitl-nogps-run2/` |
| No automatic re-arm after the link came back | no arm command after the cut in every scenario (indoor, fence, outdoor, link cut, ground cut) | all |
| Earlier scenarios on the A4 code (STOP, link cut, window, ground cut, another program) | 42 / 42: STOP disarms 11 ms after the button; link cut in the air = LAND 1.0 s later, no forced disarm, only LAND asked; ground cut = the controller disarms by itself 6.6 s later and stays disarmed; another program on the bridge = controls refused by name, arming refused while it is there (D50 / D51 replays: unit tests `FlightDroneTests`) | `sitl-nogps-links/` |
| Outbound audit of every byte the app's code sent | clean in every run (flight commands only under the fly permission, PARAM_SET only the confirmed values) | `*/verdict.txt` |
| Unit tests | 193 / 193 at the end of A4 (`swift-test-full-5.log`); 176 / 176 before the analytics and touch work; new suites: safety and checklist 32, safety write against the fake 3, analytics 7, touch sticks 7 (Python replays of the flight loop unchanged) | `swift-test-full-*.log` |
| The Mac app itself against SITL (`app-sitl/`, Debug demo pilot) | Indoor safety settings written and read back; checklist ready only after the ticks and the declaration; an old entry on the bridge was cleared at Take ("2 old addresses of ended programs removed, nothing came back"); armed, take-off to 0.6 m, hover 0.52 m; window out of front at 14.19 s -> LAND at 14.25 s, touchdown about 15.6 s, disarmed 18.60 s; controls given back. Two faults found and fixed on the way (D71) | `app-sitl/` |
| The iPhone app in the iOS Simulator against SITL, driven by taps (`ios-sitl/SUMMARY.md`) | safety settings 8 of 8 from the phone; old bridge entries cleared at Take; take-off, left stick 0.6 -> 1.2 m at 0.4 m/s, right stick pitch; Home and Lock in flight -> LAND 0.05 s later, disarmed, no re-arm when back; link cut -> the controller lands by itself, no arm after the link came back; second run: Land button -> LAND 0.06 s later; Control Center (the "inactive" path of a call) -> LAND 0.05 s later; app terminated in flight -> the controller's own failsafe LAND, relaunch read-only with no arm. A real call and a real device not tested | `ios-sitl/` |
| Flights & Logs on the real logs of 2026-12-10 | 8 logs read; report (Markdown + CSV) per log and a comparison of the two longest flights | `reports/` |
| Flights & Logs in the Mac app (pictures, light and dark) | the real flights of 10:18 and 10:21 imported from `ground/logs`; height chart with event lines, timeline, export buttons, the comparison table. Two faults seen in the pictures and fixed: a chart line was drawn straight across two minutes without a target (lines now break at a hole, test `aHoleStartsANewRun`), and a fly_keys dry-run log (`..._dry.csv`) was dated 1 Jan 1970 (test `aDryRunLogKeepsItsDate`) | `shots/a4-flights-*.png` |
| Builds at the end of A4 | Mac (Debug) and iOS Simulator: BUILD SUCCEEDED, no warning from the app's code (`build-mac.log`, `build-ios.log`) | `build-*.log` |
| Connection screen | "Clear Bridge Clients" next to "Read its settings", the bridge list ("only this app") | `shots/a4-connection.png` |

Lesson kept: SITL hovers at about 50 % throttle (46 % does not lift it), the real Q450 at 27-28 % (reports above).

### 9.7 Ground test for Belal (no propellers)

Every step runs with the four propellers off and the aircraft held on the bench. `fly_keys.py` is not running. The
failsafe that covers each step that spins the motors is named in it. The agent does none of these on the real aircraft.

**State 2026-12-10 21:15 (`docs/AERODECK_DATAFLASH_FINDINGS.md`):** the real controller reports the compass present but
unhealthy and the GPS not detected since the D60 crash, so its pre-arm checks fail and it cannot arm. Until Belal has
checked the GPS / compass module only the disarmed steps run (1, 3 and 6 on older records). Step 2 also waits for the
stability plan's Stage 2 SITL review (the 10:41 onboard log shows the LAND failsafe running the motors on the floor), then
for Belal's yes.

1. **Read-only first.** Open the app (`app/dist/AeroDeck.app`, 0.2.0 (3) or later) and connect (read-only). On the Fly screen, choose Indoor and look at the checklist:
   link, controller, sensors, battery and mode should be green. With today's settings, "Link-loss failsafe" shows RTL
   (critical for a flight, a warning for a dry run) and "Altitude fence" shows none. "Pre-arm checks" may show the
   orange "RC not found" (no receiver; D71): that is expected until the app takes the controls. Nothing is sent yet.
2. **Safety settings (only with your yes).** Press "Apply safety settings", read the eight values (FS_THR_ENABLE 3,
   FS_GCS_ENABLE 5, FENCE_ENABLE 1, FENCE_TYPE 1, FENCE_AUTOENABLE 0, FENCE_ALT_MAX 1.7, FENCE_MARGIN 0.5,
   FENCE_ACTION 2) and confirm. The app writes them only while the controller reports disarmed, then reads each back:
   the result line must say "written and read back". The checklist's failsafe and fence items turn green.
   Any other ground program can check them too; the old values are listed in the app's journal to put them back.
3. **Bridge clients.** In the connection settings press "Clear Bridge Clients". The app clears the list only while the
   controller reports disarmed and names any program that comes back within 3 s.
4. **Dry run, link cut.** Take the controls in dry run (limit 15 %). Failsafe: the STOP button (b) and, if the link
   goes, the controller's own radio failsafe 1 s after the last stick command. Arm with a, raise to about 10 % with w,
   then switch the Mac's Wi-Fi off. Expected: about 1 s later the controller's failsafe takes over (LAND after step 2;
   with today's `FS_THR_ENABLE 1` RTL if it has a GPS fix and a home, else LAND) and, on the ground, stops the motors by itself (SITL: disarmed 6.6 s after the cut). Switch the Wi-Fi on: the app must show disarmed and must not arm again by itself.
5. **Dry run, window.** Take the controls in dry run, arm, about 10 %, then click another window. Expected: "window
   not in front: landing" and the motors stop. Failsafe: STOP (b).
6. **Flights & Logs.** Open the record of step 4: the charts, the time line (armed, link gap, disarmed) and the
   report export (Markdown and CSV) should match what you saw.
7. **iPhone (installed, D72).** Dry run only: the sticks do nothing on the ground; lock the phone while armed
   at 10 % and the motors must stop. Failsafe: STOP, and the radio failsafe 1 s after the phone stops sending.

Not testable without propellers: the AltHold stop under the fence (SITL: 1.22 m for 1.7 m - 0.5 m) and the fence
overshoot in Stabilize (SITL: several metres, section 9.6). Those wait for a tethered flight with your approval.
