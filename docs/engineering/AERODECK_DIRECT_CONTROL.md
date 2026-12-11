# AeroDeck direct control (B29, decision D75)

Working document for Belal's request of 2026-12-10 (B29): the flight controller holds height, level and heading;
AeroDeck only sends the movement the pilot asks for; a released stick stops every movement command; the sticks
respond gradually. Nothing here was written to the real aircraft; nothing here flew it.

## 1. What changed in the app

| Area (B29 item) | Before | Now | Where |
|---|---|---|---|
| Who holds the height (Stable Hover, Altitude Hold) | The app ran its own height loop (fly_keys.py port): a target height, the app moved the throttle stick to reach it | The screens fly **direct**: ArduCopter ALT_HOLD holds the height; the app sends a climb *rate* only while the pilot asks; a released stick sends exactly 1500 (the controller's "hold") | `Flight/FlightLoop.swift` (`direct` branch), `FlightSettings.forScreen()` |
| Smooth Touch Controls | Raw stick value, straight to the channel | `StickShaper`: dead band, expo curve, rise ramp, faster return ramp; a reversal passes through zero first; dt clamped | `Flight/StickShaper.swift` |
| Smooth Takeoff | Target jump to the take-off height | Climb at 0.3 m/s until about 0.2 m under the take-off height, then the controller holds; horizontal sticks free only above 0.3 m | `FlightLoop` take-off segment |
| Smooth Landing | Descent by moving the target | Descent at most 0.3 m/s; under 0.25 m the app hands over to the controller's LAND (0.4 m/s request until LAND) | `FlightLoop` "low: landing" |
| Heading Stabilization | Turn keys only | Yaw at most 30°/s, shaped; centred yaw = the controller holds the heading; the monitor watches the heading after each turn | `FlightMonitor` |
| Sensor Health Monitoring | Pre-flight checklist only | In flight: sensor health bits, EKF flags, barometer height next to the estimate, motor saturation, heading drift. Gyro/accelerometer/barometer failing 1 s, or EKF attitude/height lost 1 s → LAND; broken estimate on the floor with motors at 55 %+ → STOP; others are warnings shown in red | `Flight/FlightMonitor.swift` |
| Motor Balance Analysis | Mean and spread of motor outputs | Steady-hover samples only; front-back, right-left, CCW-CW and one-corner findings in plain words; shown on the Flights screen and live in flight | `Flights/MotorBalance.swift`, `MotorBalanceCard` |
| Intelligent Calibration | Separate Python tools (`mav_level.py`, `mav_compass_cal.py`) | A 20 s rest check on both screens judges level, accelerometer, gyro bias, heading creep, barometer noise and drift, compass field; each finding names the fix (one of the existing tools, a restart, foam) | `Flight/RestCheck.swift`, `RestCheckCard` |
| Stabilize | Offered on the Mac | Removed from every screen (`Mode.screenModes`); a stored Stabilize falls back to Dry run | `Q450CockpitApp.swift` |

Kept on purpose: the old ground-side height loop stays behind `FlightSettings.direct = false` (the default)
because the Python replay tests prove the port of `fly_keys.py` byte for byte; no screen uses it.

Not done on purpose:
- The app does not send calibration commands: the gate (`Outbound.swift`) still refuses them, and a calibration
  changes the real controller, which waits for Belal's approval (B29).
- No Position Hold: there is no position sensor indoors; sideways drift is not corrected and is not shown as held.

## 2. Telemetry added to the flight link

Only in direct control: SERVO_OUTPUT_RAW every 200 ms (motors), EKF_STATUS_REPORT every 500 ms, SCALED_PRESSURE
every 200 ms (barometer height beside the estimate). About 0.45 kB/s more on the 5.7 kB/s serial link. The gate
accepts exactly these intervals (`TelemetryRates.flightExtra`); a faster request is refused (test
`DirectControlGate`).

## 3. Tests

- `swift test` in `app/Q450Core`: 222 tests in 39 suites passed (final run after the iPhone-screen fixes; 194 before B29).
- New suites: `StickShaping`, `DirectControlInTheLoop` (a simulated ALT_HOLD vehicle in the loop),
  `MotorBalanceAnalysis` (log 5 and log 6 of the real aircraft give the same front-back share as `hover.py` within
  0.1 %), `DirectControlGate`, `RestCheckAdvisor`.
- Changed on purpose: `FlightGate` (the three new intervals are allowed, a 20 ms motor interval is still refused) and
  `FlightScreenDefaults` (the screen's j key text says "take off to about").

## 4. SITL (ArduCopter 4.7.3, the app's own code through the stand-in bridge)

Scenario `direct` of `q450-tool sitl` (`app/Q450Core/Sources/q450-tool/SITL.swift`), no GPS (indoors), touch
sticks fed to `FlightControl.sticks` every 80 ms as the iPhone does, a lifted finger = centred sticks sent. Two
runs, the second with the B28 values plus the proposals loaded last (`direct_sitl/proposed.parm`,
`tools/sitl_run.sh` now takes `SITL_EXTRA`). Heights are the simulator's truth, read behind the bridge.

| Measured | Today's values (`PILOT_SPD_UP 2.5`) | Proposed (B28 + `PILOT_SPD_UP 1.0`, `PILOT_SPD_DN 0.5`) |
|---|---|---|
| Checks passed | 18 of 18 | 18 of 18 |
| Take-off (j / Take off): 0.05 → 0.4 m | 0.7 s | 0.6 s |
| Take-off peak, then hold (target "about 0.6 m") | 0.55 m, then 0.52-0.53 m | 0.54 m, then 0.50 m |
| Hands off 8 s: height band | 0.52-0.53 m | 0.49-0.50 m |
| Hands off 6 s: heading change | 0.0° | 0.0° |
| Full climb stick 1.5 s | 0.53 → 0.82 m | 0.50 → 0.82 m |
| ... finger lifted: further rise | 0.31 m | 0.27 m |
| Full right stick 1.5 s: lean, then 1.5 s after release | 6.0°, then 0.0° | 6.0°, then 0.0° |
| Full turn stick 2 s, then finger lifted | 47°, then 9° more | 50°, then 9° more |
| Stalled screen (nothing sent) after a turn: further turn | 16° | 15° |
| A second full climb near the ceiling (1.2 m) | stopped at 1.14 m ("at the ceiling: climb stopped") | stopped at 1.10 m |
| Health warnings in this normal flight | none | none |
| Full descent stick | 0.3 m/s, LAND asked at about 0.1 m, disarmed 2.3 s later | the same, disarmed 2.4 s later |
| STOP needed / bytes outside the gate | none / none | none / none |

A first pair of runs released the sticks by sending nothing (a stalled screen), so the loop held the last
reading for 0.3 s (D68): rise after a climb 0.40 m / 0.37 m and 16° / 14° after a turn (`run1_*` files). The
iPhone sends centred sticks when the finger lifts, so the scenario was corrected; both cases are kept.

Earlier Stage 2 runs with full sticks (`AERODECK_STAGE2_SITL.md`, `sitl_stage2.py`): a full climb stick released
after 1 s keeps rising 2.17 m at `PILOT_SPD_UP 2.5` and 0.67 m at 1.0; a full descent keeps falling 2.22 m today and
0.28 m with `PILOT_SPD_DN 0.5`. The app never asks for a full stick (0.4 m/s up, 0.3 m/s down), so these values
matter when anything else sends the sticks (fly_keys.py, a future radio) and as a limit if the app misbehaves.
`MOT_THST_HOVER 0.30` against 0.353: no measurable difference in ALT_HOLD (the controller learns the hover value
within about 15 s, `MOT_HOVER_LEARN 2`).

## 5. The iPhone app against SITL (touch, the real screens)

AeroDeck 0.3.0 (4) in the iPhone 17 simulator, connected to the stand-in bridge in front of SITL with the B28 values
plus the proposals (`direct_ui/ios_sitl.*.log`, screenshots `direct_ui/ios_sitl_*.png`). Sticks dragged by touch
on the Fly screen; heights from the relay log (the simulator's truth, once per second).

| Step | Seen |
|---|---|
| Rest check (20 s, spirit level ticked) | all green: level 0.1°/0.1°, 1.001 g, gyro 0.03 °/s, heading +0.2°, barometer noise 0.00 m |
| Controller safety settings | the Indoor values match (FS_GCS 5, FS_THR 3, fence 1.7 m, margin 0.5, action LAND) |
| Take the controls | ALT_HOLD, "Climb" row shown (no target), "Asked: on the ground"; a stale app client on the bridge list is cleared first |
| Take off | 0.3 m/s, "take-off done: holding about 0.6 m", held 0.50-0.54 m for about 10 s, heading drift 0° |
| Left stick up about 2 s | channel 3 1635 → 1760, 0.51 → 1.19 m, "at the ceiling (1.2 m): climb stopped", then 1.17-1.23 m with sticks centred |
| Right stick sideways about 2 s | channel 1 1615, back to 1500 on release, height 1.21-1.23 m |
| Left stick turn | channel 4 1582-1591, heading 1° → 45°, then 44° held, drift 0° |
| Land (time limit in flight 1, button in flight 2) | LAND at about 0.5 m/s, disarmed by the controller, the screen shows "disarmed" |
| Flights screen | motor balance 921 steady samples, M1-M4 1599/1600/1600/1599 µs, "Balanced"; clipping 0, link gaps 0 |

Found on the phone screens and fixed in this session (both checked in a second flight, `ios_sitl_11/12`):
- The flight record drew a "target height 0.6 m" line across the whole flight, although in direct control the
  controller holds the height and the app has no target after take-off. `target_m` is now 0 once the take-off is
  done (`FlightLoop`, test `noTargetHeightIsRecordedOnceAirborne`).
- "at the ceiling (1.2 m): climb stopped" was shown as an error (it matched "stop"). It is now a warning: the limit
  did its job (`FlightEvent.kind`, test `controllerTextsAreSortedBySeverity`).
- The pre-flight fence line still mentioned Stabilize; it now says both the fence and the app ceiling are limits,
  not a guarantee, because both act on the height estimate (`Preflight.swift`).

Not seen on the phone: the stick descent hand-over to LAND under 0.25 m (in flight 1 the app's 60 s time limit
asked for LAND first; flight 2 landed with the button). It is covered by the `direct` SITL scenario (section 4)
and `DirectControlInTheLoop`. Haptics need a real phone.

## 6. Results, proposals and what still blocks a safe flight

### Proposed controller values (K35, `params/2026-12-10_b29_direct_control.set`, NOT written)

| Name | Now | Proposed | Status |
|---|---|---|---|
| `PILOT_SPD_UP` | 2.5 | 1.0 | Belal's (B29), SITL done: helps |
| `MOT_THST_HOVER` | 0.351 | 0.30 | Belal's (B29), SITL done: harmless, no measurable effect in ALT_HOLD |
| `PILOT_SPD_DN` | 0 (= 2.5) | 0.5 | Belal's yes (B30), SITL done: helps |

Written only with B28's set and under its conditions (Stage 1 checks, sensor repair, Belal's final approval).
Not proposed: `ATC_INPUT_TC` (the app ramps instead), `PILOT_Y_RATE` (the app limits the turn to 30°/s),
`PILOT_TKO_ALT_M` (the app's take-off already hands over under the take-off height).

### Still blocking a safe flight (none of them is solved by software)

1. The controller refuses to arm: GPS/compass module not detected and compass unhealthy since D60 (K28).
2. Bridge power and serial wires (K29): both payload flights lost the uplink on the aircraft side.
3. Motor M2, its propeller, and the centre of gravity (K31): onboard logs 5 and 6 (payload flights) show the rear motors working 4.8 % and 13.6 % harder.
4. Bottom plate broken (K18).
5. B28's indoor values and K35 are not written: today a GPS fix turns a link loss into RTL with a climb, and
   there is no altitude fence on the controller.
6. Indoors the barometer is the only height sensor: propeller air moved it 0.5-0.9 m in the logs; foam cover and
   a re-check with the rest check. Without a rangefinder the height is never exact.
7. No position sensor: sideways drift is not held. The app does not show or claim Position Hold.
8. An accelerometer error in LAND can still climb or push on the floor (K33): no 4.7.3 parameter stops it; the app
   now stops the motors on the floor, in the air it only warns.
9. The ceiling (app and fence) is not a guarantee: the fence acts after the height estimate, which the barometer
   errors above can move.
