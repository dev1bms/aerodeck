# AeroDeck flight stability, control and safety: study and staged plan

Date 2026-12-10. Brief: `docs/BRIEF_AERODECK_STABILITY.md` (Belal, verbatim; decision B25).
**Status: study and plan only, waiting for Belal's review and approval. Nothing was implemented, no
parameter was written, no flight was made, and the aircraft and its bridge were not contacted.**

## 0. Method, sources and limits

Four read-only audits ran on 2026-12-10 between 20:06 and 20:40:

| Audit | What was read | Evidence kept |
|---|---|---|
| App and Python code | `app/Q450Core` (sources and tests), `app/Q450Cockpit`, `ground/*.py`, `firmware/tools/*.py`; `swift test` run once with its own build folder | test log and file snapshot in the session scratchpad (not kept) |
| Controller and hardware | `params/*.param` (5 snapshots), live read of 19 values on 2026-12-10 13:13 (`app/build/evidence/real-131304-tcp-pack128/watch.txt`), hardware docs and datasheets, ArduCopter 4.7.3 source (`~/ardupilot`, the flashed commit) and ardupilot.org docs | `docs/audit/2026-12-10/fc/` |
| Flight logs | 43 `ground/logs/*.csv` + 2 app logs (`app/build/evidence/a34/`): 62 armed stretches, 21 above 0.3 m | `docs/audit/2026-12-10/logs/` (scripts, `table.md`, `analysis.txt`, charts) |
| Documents | every file under `docs/`, READMEs, ledgers of the app stages, the running A4 session | `docs/audit/2026-12-10/docs_audit_report.md` |

Labels used below: **[O]** observed in a file, log or test run; **[S]** ArduCopter 4.7.3 source; **[D]**
ArduPilot documentation; **[I]** inference, not executed.

Limits that matter for every conclusion:
- The newest full parameter snapshot is from **2026-12-08**. Anything changed later on the controller is
  unknown, except the 19 values read live on 12-10.
- The controller's onboard logs (16 MB flash) were **never downloaded**. They hold yaw, per-motor output,
  barometer, compass, EKF and failsafe events that the ground logs do not have.
- Stage A4 (another session) was editing `app/` and `docs/` during the audit. Files that changed while we
  read them: `Preflight.swift` (D71), `Q450CockpitApp.swift`, `BridgeSetup.swift`, `WhitelistTests.swift`,
  `SafetyTests.swift`, `DemoPilot.swift`, `DECISIONS.md`, `APP_PLAN.md`, `PROJECT_STATE.md`. Code findings
  refer to the copy taken at 20:10.
- "Height" in the logs is the controller's barometer-based reading minus its value at arming. It is not a
  measured true height.

## 1. Summary of findings

1. **Every fall in free flight started with a motor cut or a contact, never with the aircraft losing
   attitude while the motors ran** [O]. In 17 of 21 airborne stretches the motors were cut at a reading of
   0.31-1.90 m: STOP key 12 times, automatic heartbeat cut 3, tilt cut 1, link lost 1. Seven of them ended
   at 30 degrees or more, up to inverted. Fall times match free fall. Hands-off attitude held
   roll -0.09 +/- 0.88 deg, pitch +0.22 +/- 0.81 deg (72 s).
2. **Up/down movement has three sources added together** [O/I]:
   - barometer reading errors: the SPL06 sensor is uncovered; dips of -0.2 to -0.7 m during spool-up
     (15 of 25 take-offs), single-step jumps of +0.6 to +1.6 m at lift-off (12 take-offs), 7.4 m drift in
     41 min while disarmed at 41.9 C;
   - the ground program's own height loop: it turns a target height into climb-rate stick values over
     Wi-Fi with 1.0-1.4 s total delay and a +/-0.4 m/s limit, giving +0.26 to +0.32 m overshoot at both
     gains tried and continuous hunting (height sd 0.10-0.17 m while it corrects, 0.02-0.05 m while quiet);
   - `MOT_THST_HOVER` 0.351 against a real hover of 0.22-0.28, and no battery-voltage compensation
     (`MOT_BAT_VOLT_MAX/MIN 0`): hover output was 34-37 % at 10.3 V and 24-28 % at 12.2 V.
3. **Left/right and forward/back drift cannot be removed indoors with this hardware** [O/S/D]. Indoors no
   mode holds a horizontal position: no position source, the EKF runs in constant-position mode, and this
   1 MB firmware build has optical flow, beacons and visual odometry compiled out. The drift itself was
   never measured (no position data). What can be reduced: level error, the +0.22 deg nose-up bias seen on
   all three days, hover and voltage errors, propeller and motor imbalance.
4. **Heading changes were never logged** [O]. Yaw is received but not written. Prime suspect: the compass,
   calibrated indoors (fitness 15.8 against a relaxed limit of 32), with no motor-interference compensation
   (`COMPASS_MOT* 0`), no mast, and a field reading of 665 mG at rest indoors. Alternative: a yaw-torque
   imbalance (twisted arm, motor or propeller). Not measurable until yaw is recorded.
5. **The crash of D60** [O/S]: in Stabilize, mid-stick equals `MOT_THST_HOVER` (0.351), which is far above
   real hover, so the 50 % key gave thrust/weight 1.12-1.2: a climb at up to 2.06 m/s into the ceiling
   (impact 193.17 s, vibration 53), then STOP turned it into a 2 m fall and an inverted landing. The
   follow-up D61 set the Stabilize key to 30 %, which maps to about 0.18 thrust: below hover, so it will
   probably not lift off at all [I].
6. **The controller's own protection is not what the documents say** [O/S]:
   - `FS_THR_ENABLE 1` means RTL, not land: with a GPS fix and home, a link loss climbs toward 15 m for up to
     about 4 s before the GCS failsafe turns it into LAND (D58). Without position it lands after a 4 s hold.
   - The radio failsafe fires after 1 s without overrides (`RC_FS_TIMEOUT 1`), shorter than the 1.1-1.5 s
     link freezes seen in flight; the mode does not return when the link does.
   - No fence (`FENCE_ENABLE 0`), so no ceiling in ALT_HOLD and none at all in Stabilize.
   - Battery failsafe on raw voltage only, `BATT_ARM_VOLT 0` (arming allowed on a flat pack).
   - The Indoor settings built by A4 (D65) were **never written** to the real controller: zero PARAM_SET
     messages in every real outbound log of the app.
7. **The onboard log flash is full and overwrites its oldest log at every arming** [O/S]. The D60 crash
   log is probably still there. Downloading all logs before the next arming is the first action of this plan.
8. **Best achievable with the current hardware** [S/D/I]: indoors, ALT_HOLD holds attitude, height
   (barometer) and heading, but **not position**: the pilot must keep correcting drift. Outdoors with a good
   GPS fix, Loiter/PosHold can hold position and brake when the sticks are released (the DJI-like behaviour
   Belal describes). It is achievable with conditions and has never been tested on this aircraft.

## 2. Hardware and sensors as they are

| Item | Identified as | Limits | Calibration state |
|---|---|---|---|
| Flight controller | Matek F405-HDTE (STM32F405, 1 MB), ArduCopter 4.7.3 `MatekF405-TE` | reduced build: no optical flow, beacons, gyro FFT, visual odometry, FlowHold; rangefinders Benewake only [S hwdef]. CPU 30 %, 19.6 KB free [O] | — |
| IMU | ICM-42688-P, one only | no redundancy, one EKF core, no temperature calibration | accel 6-point done 12-07 (offsets <= 0.11, scales within 0.11 %); gyro at every boot; level 12-08 (trim 0.40 / 0.78 deg) |
| Barometer | SPL06-001 | **uncovered**; 7.4 m drift in 41 min disarmed at 41.9 C; prop-wash jumps up to about 3 m (D60) | zeroed at boot and at arming |
| Compass | QMC5883P inside the SEQURE M10 GPS module | on the top plate, no mast; 665 mG at rest indoors | onboard cal indoors, fitness 15.8 (limit relaxed to 32, D27); no CompassMot; no outdoor heading check |
| GNSS | u-blox M10 on UART5 (no DMA) at 230400 | **never had a fix** (0 satellites, indoors); expert review P20 (115200) accepted, not applied | — |
| Power sensing | voltage only (`BATT_MONITOR 3`) | **no current sensor**: no mAh, no sag-compensated voltage, no current-based CompassMot | voltage calibrated (`BATT_VOLT_MULT 21.18`) |
| ESCs | 4 x unbranded 30 A, PWM 490 Hz | no telemetry, no RPM; firmware and low-voltage cut-off unknown | ESC calibration done 12-07 |
| Motors, props, battery | A2212 1000 KV, 1045 props, 3S 8000 mAh | hover 0.22-0.28 at 11.3-12.2 V; 0.63-0.67 peak with payload (AltHold doc calls > 0.70 dangerous) | — |
| Onboard logging | 16 MB dataflash, `LOG_BITMASK` default | full (8 logs, about 16 MB), oldest overwritten at each arming; IMU 25 Hz, ATT/PID/RCOU/CTUN/VIBE 10 Hz; no batch sampler; `LOG_DISARMED 0` | never downloaded |
| Link | ESP32-S3 DroneBridge 2.4.1; RC override is the only control path | **no RC receiver**; freezes 1.1-1.5 s in flight (K15); no capacitor on the power input | `trans_pack_size` 128 (D46), own network (D52), UDP (D49) |

Telemetry the aircraft already sends [O]: ATTITUDE 20 Hz, VIBRATION 20 Hz, VFR_HUD 10 Hz,
GLOBAL_POSITION_INT 10 Hz, SERVO_OUTPUT_RAW 5 Hz, RC_CHANNELS 5 Hz, RAW_IMU 2 Hz, EKF_STATUS_REPORT 1 Hz,
GPS_RAW_INT 1 Hz. Much of what the analytics need is already arriving and simply not recorded.

## 3. Current state, classified

Classes: **IV** Implemented and Verified, **INV** Implemented but Not Verified, **PI** Partially
Implemented, **NI** Needs Improvement, **NOT** Not Implemented, **HW** Not Achievable with Current Hardware.
Verification kinds: RA real aircraft in flight, RB real aircraft on the bench, SITL simulator, FAKE fake
drone or pretend controller, UT unit test.

### 3.1 Calibration (brief section 3)

| Function | Class | Evidence |
|---|---|---|
| Any calibration from AeroDeck | NOT | the outbound gate refuses calibration commands (`Outbound.swift:23, 503`) |
| Accelerometer 6-point | IV (RB, outside the app) | 12-07, offsets in the 12-08 snapshot |
| Gyro | IV (automatic at boot) | `INS_GYR_CAL 1` |
| Level | INV | `mav_level.py`, 12-08, "Trim OK", attitude at rest -0.06/-0.03 deg; never checked in flight |
| Compass | PI | indoor cal at relaxed fitness (D27); no heading check, no CompassMot |
| Barometer | NI | no cover; thermal drift; no tool |
| Motor balance | PI | motor spread computed for read-only recordings only (`FlightRecord.swift:131-139`); not for app flights |
| Vibration analysis | PI | worst value and clipping shown; no spectrum; no notch (`INS_HNTCH_ENABLE 0`) |
| PID tuning | NOT | all `ATC_*` and `PSC_*` at defaults |
| EKF health | PI | shown and in the checklist; not recorded |
| Bias and drift detection, calibration wizard | NOT | — |

### 3.2 Stable hover and stabilisation (section 4)

| Function | Class | Evidence |
|---|---|---|
| Attitude stabilisation | IV (RA) | hands-off within about 1 deg |
| Height hold via the ground program's loop on ALT_HOLD | NI (RA) | 0.26-0.32 m overshoot, hunting, 1.0-1.4 s loop delay |
| Height hold from the app | INV (SITL) | same loop, ported line by line (D53) |
| Ceiling in height hold | IV (SITL) | stops at 1.22 m |
| Heading hold | INV | never logged |
| Stick shaping | PI | fixed tilt taps (0.3 s pulses reaching 4.5 of 6 deg); linear touch sticks |
| Release of input, yaw only in the air, rate limits | IV (UT) | — |
| Hover and voltage settings | NI | `MOT_THST_HOVER` 0.351 vs 0.22-0.28; `MOT_BAT_VOLT_*` 0 |
| Indoor horizontal drift removal | HW | no position source |

### 3.3 Position hold (section 5)

| Function | Class | Evidence |
|---|---|---|
| Indoor position hold | HW | no source; firmware has flow/beacons/VIO compiled out |
| Outdoor Loiter / PosHold | NOT | the app builds only Stabilize, ALT_HOLD and LAND (D54); GPS never had a fix |
| GPS gating of RTL in the checklist | INV (SITL) | D66 |
| Position-source abstraction | NOT | — |

### 3.4 iPhone flight control (section 6)

| Function | Class | Evidence |
|---|---|---|
| Discovery, shared Wi-Fi | IV on Mac (RB), INV on iPhone | D35, D46, D52 |
| Direct link to the aircraft's own network | PI | works from the Mac (D52); joining from inside the iPhone app not implemented |
| Touch sticks | INV (UT) | D68; never on a device or the iOS Simulator against SITL (K27) |
| Live data while flying | PI | height, target, battery, mode only; no data age, no link quality |
| Mac/iPhone conflict prevention | NI | checked only before arming (`FlightControl.swift:337-343`); `fly_keys.py` checks nothing |
| Screen lock, call, backgrounding | INV | lands on scene change (`Q450CockpitApp.swift:331-346`); no background task; never on a device |
| Protection independent of the phone | PI | controller failsafes exist but not the planned values (D65 not applied) |

### 3.5 Analytics (section 7)

| Function | Class | Evidence |
|---|---|---|
| Flight recording | IV | read-only recordings 4 Hz; app flights keep only their CSV (recorder paused in flight, K27) |
| Height, attitude, motors, vibration, link, battery | PI | **no yaw or heading**, no per-motor outputs, no link columns in app-flown CSV |
| Event and mode timeline, battery analytics, before/after comparison | IV (UT) | D67 |
| Command versus response, unintended movement, causes with confidence | NOT | — |
| Current / mAh | HW | no current sensor |
| Onboard log download | PI | download works (`downloadsALogByteForByte`); nothing parses the logs |
| Reports | PI | Markdown and CSV |

### 3.6 Safety (section 8)

| Function | Class | Evidence |
|---|---|---|
| Pre-flight checklist and declaration | IV (UT) / INV on aircraft | D66; gate lives in the app target, not in the core |
| Battery low LAND | IV (RA 12-08) | raw voltage only; `BATT_ARM_VOLT 0` |
| Altitude limit | IV in height hold (SITL), NI in Stabilize | Stabilize has no ceiling; D60 on the real aircraft; SITL overshoot 2.5-5.1 m over the fence in Stabilize |
| Link loss: ground side (D37, D38) | IV (FAKE, SITL, UT) | Python and Swift identical; real flight 10:41 landed by rule but the link never came back |
| Link loss: controller side | NI | `FS_THR_ENABLE 1`, `RC_FS_TIMEOUT 1`; never exercised on this aircraft |
| Command conflict (two programs) | NI | `fly_keys.py` can override an app flight; no check in flight |
| Emergency landing (`l`) | IV in hold (SITL), NI in Stabilize | Stabilize "landing" is a 15 %/s throttle ramp, close to a fall |
| RTL | PI | failsafe only; no decision logic beyond the profile |
| Emergency STOP (`b`) | IV (RA) | works in 11-13 ms (SITL); **drops the aircraft**; needs a live link |
| Stale command prevention (D50, D51) | IV (FAKE, UT) | present in Python (`fly_keys.py:157-158`) and Swift (`FlightDrone.swift:339-342`) with replayed tests; never on the aircraft |
| Automatic re-arm prevention | IV (SITL) | one SITL run (19:47) failed this check, unexplained |
| Unexpected movement detection | PI | tilt and vibration stops only |
| Contradictory sensor readings | PI | median-of-5 height only |
| Outbound gate and flight permit | IV (UT) | D54 |

### 3.7 Architecture and performance (section 9)

| Function | Class | Evidence |
|---|---|---|
| SwiftUI app with shared macOS/iOS core, MAVLink, UDP/TCP | IV (UT, RB, SITL) | 190 tests, 189 passed at 20:11; the one failure was a test scanning the app target, rewritten by A4 at 20:16 |
| Connection reliability | NI | K15 freezes; D46 smaller packets help (median interval 0.06 s on UDP) |
| Module boundaries | NI | `AircraftSession` 691 lines with several jobs; take-off gate outside the core |
| Error handling | PI | 48 `try?` in the core; Python: an unexpected exception cuts the motors (K20) |
| Logging in flight | NI | written synchronously in the flight path |
| CPU, memory, UI responsiveness | NOT measured | — |

## 4. Why the aircraft moves by itself: evidence and confidence

| # | Cause | Evidence | Confidence | Test that settles it |
|---|---|---|---|---|
| 1 | Motors cut in the air (STOP key, automatic cuts) | 17/21 airborne stretches; 7 at >= 30 deg afterwards | high | land with `l` / LAND instead |
| 2 | Barometer reading errors near the floor | dips, jumps, ground offsets, thermal drift | high that they exist; medium for the mechanism | cover the sensor; video against a tape |
| 3 | Delay and saturation of the ground height loop | 0.91 s command-to-climb lag (r 0.82) + 0.4 s filter + data age; overshoot at both gains | medium-high | 30 s hover with the stick centred vs the loop |
| 4 | No horizontal position source indoors | configuration, EKF constant-position mode | high (structural); size not measured | grid video; GPS outdoors |
| 5 | Link freezes and heartbeat-only gaps feeding the cut rules | 8 freezes > 1 s, 3 heartbeat cuts, 1 total loss | high | per-message sequence counters; bridge statistics after a flight |
| 6 | Stabilize mid-stick = `MOT_THST_HOVER` too high | D60 and the earlier 31 % / 50 % app stretches | medium (high from the source) | read `MOT_THST_HOVER`; onboard CTUN log |
| 7 | Hover and voltage settings wrong | 0.351 vs 0.22-0.28; output tracks (voltage ratio)^2 | high | `CTUN.ThH/ThO` against `BAT.Volt` |
| 8 | Level error plus nose-up bias | +0.22 deg every day; true level error not observable | medium | spirit level on the bench; drift video |
| 9 | Damage after drops | vibration 27-36 in the flight after the 12-09 drop | medium | inspect and balance propellers, check arm twist |
| 10 | Heading: compass interference or yaw imbalance | config; yaw-left pressed 9 times, right 0 | low | record yaw; `MAG` vs throttle in onboard logs; `PIDY.I` |

Rejected or not supported: vibration as a general cause (median 4-6 m/s^2); roll/pitch loop instability
(sd 0.85 deg); Wi-Fi command delay (15 ms); a consistent pilot direction bias; a divergent height loop;
battery sag in the free flights; `fly_keys.py` logic behind D60 (the app was in Stabilize).

Charts: `docs/audit/2026-12-10/logs/chart_d60_crash.svg` (D60 sequence) and `chart_hold_225040.svg` (the
height loop's lag and overshoot on 12-09).

## 5. Safety review

Strengths, kept as they are: D37/D38 (lost link lands and reconnects), D50/D51 (re-send until answered,
newest command wins) in both programs with replay tests; the outbound gate and flight permit (D54); the
checklist and profiles (D64, D66); every write to the controller needs a confirmation and is read back (D65).

Weak points, most severe first:

| # | Weak point | Where | Remedy (in stage) |
|---|---|---|---|
| W1 | Controller failsafe values: RTL with a GPS fix, no fence, 1 s radio timeout vs 1.1-1.5 s freezes | parameters | Stage 2 |
| W2 | STOP drops the aircraft from any height; 12 of 17 cuts in the air were the STOP key | `b`, STOP buttons | Stage 3 (Belal's choice, section 9) |
| W3 | Stabilize: mid-stick far above hover, no ceiling, "landing" is a throttle ramp | app, Python | Stages 3 and 5 |
| W4 | A second program can take over during a flight; conflict checked only before arming | `fly_keys.py:379, 516`; `FlightControl.swift:337-343` | Stage 3 |
| W5 | Quitting the Mac app while armed forces a disarm in the air | `FlyView.swift:493-502` | Stage 3 |
| W6 | Any unexpected Python exception cuts the motors | `fly_keys.py:127, 530-536` (K20) | Stage 3 |
| W7 | iPhone background landing has no background task and never ran on a device | `Q450CockpitApp.swift:338-343` | Stages 3 and 8 |
| W8 | Take-off gate outside the core and never re-checked in flight | `FlightControl.take()` | Stage 3 |
| W9 | A refused arm stays queued for re-send; nothing reacts to an unexpected re-arm | `FlightDrone.swift:194-201, 337-342` | Stage 3 |
| W10 | No data age or link quality shown while flying | `FlightLoop.swift:128-156` | Stages 3 and 4 |
| W11 | Link cut while armed on the ground: motors keep turning about 6.3 s (D57) | controller timing | Stage 2 (verify in SITL) |
| W12 | Arming allowed on a flat pack; payload flights at 65-67 % output | `BATT_ARM_VOLT 0` | Stage 2 |
| W13 | Documents state wrong safety facts (link loss = land) | `PROJECT_STATE.md`, `APP_PLAN.md` | Stage 0 |

## 6. Limits of the current hardware

**Achievable at best (targets to verify, not promises):**
- Attitude: hands-off within about 1 deg (already measured).
- Height, indoors, ALT_HOLD with the barometer covered and the stick centred: in the order of +/-0.1 to
  0.2 m around the set height at 1 m and above [I]. Near the floor (below about 0.5 m) prop wash and ground
  effect keep the reading unreliable.
- Heading: held by the gyro over short periods; over longer periods only as well as the compass allows
  indoors. A yaw source without the compass indoors is a question for SITL, not a recommendation [I].
- Horizontal position indoors: **not held**. Achievable: a lower and less directional drift rate (level,
  hover, voltage, balance fixes). The pilot keeps correcting.
- Outdoors with GPS: Loiter/PosHold, typically 1-2 m wander with this module [I] (1.5 m CEP datasheet).

**Not achievable without additional sensors or another flight controller:**

| Function | Needs |
|---|---|
| Indoor position hold, braking to a stop indoors | optical flow + rangefinder (and a custom firmware build), or beacons / visual odometry (needs a 2 MB board) |
| True height above the floor | rangefinder |
| mAh used, sag-compensated battery failsafe, current-based CompassMot | current sensor |
| RPM-based notch filter, motor health per ESC | ESCs with telemetry or bidirectional DShot |
| Sensor redundancy (second IMU/EKF core) | another board |
| Independent control path when Wi-Fi fails | an RC receiver |

## 7. The plan, in stages

Order follows Belal's priority: Safety, Stability, Reliability, Performance, User Experience. Stage 1 comes
first because the onboard logs are overwritten at every arming.

**Test ladder for every stage**: unit tests, then fake drone / replays, then SITL (ArduCopter 4.7.3, D57),
then the real aircraft disarmed (read-only), then armed with **propellers off** (failsafe named first),
then a flight with propellers **only with Belal's explicit approval for that flight, started by him**.
**Parameter protocol**: snapshot before, change list with reasons, Belal's yes, write through the
whitelist with read-back, snapshot after, decision recorded. Nothing hides a drift or a sensor fault.

### Stage 0: Coordination (no aircraft, no code)
- Wait for A4 to record its close (it edits `Flight/`, `Preflight`, `TouchFlyView`, `FlightAnalytics`,
  `Outbound`, `AircraftSession`, `Bridge*`: overlap with sections 4, 6, 7, 8, 9 is high). Fold its open items
  (K27, the no-prop ground tests of APP_PLAN 9.7, Belal's yes to the Indoor settings) into Stages 2, 3 and 8.
- One writing session at a time on `app/` and `ground/`; a local Git repository is recommended (decision).
- Fix the wrong statements in `PROJECT_STATE.md` / `APP_PLAN.md` (link loss is RTL with a fix; 0.24 s bursts
  are now 0.035-0.06 s; gamepad dropped).
- Acceptance: A4 closed; documents agree with the parameters; this plan approved.

### Stage 1: Evidence capture (read-only on the aircraft)
- Belal powers the aircraft, propellers off, disarmed. The app downloads **all onboard logs** (existing
  download) and reads all parameters into `params/2026-12-1x_audit.param`; bridge statistics (uptime, reset
  reason) are read. Belal checks the damage (K25): propellers, arm twist, motor mounts.
- Bench baseline, 10 min disarmed, still: barometer drift and temperature, gyro bias, compass magnitude.
- Analyse the onboard logs: D60, the 10:41 flight (what the aircraft did when the link died), radio
  failsafe events during freezes (`ERR`, `MODE` reason), yaw (`ATT.Yaw`, `MAG` vs throttle, `PIDY`),
  `CTUN.ThH/ThO`, per-motor `RCOU` balance, `XKF` innovations.
- Files: `params/`, `docs/audit/<date>/`, an analysis script (pymavlink pinned, LGPL-3.0, or a small own
  parser; decision).
- Acceptance: every log saved with size and checksum; parameter snapshot saved; a report answering the
  yaw, link-failsafe and D60 questions with confidence levels.

### Stage 2: Controller-side protection (parameter writes, each approved)
- Indoor values (D65 path, already built): `FS_THR_ENABLE 3` (LAND), `FS_GCS_ENABLE 5`, altitude fence for
  ALT_HOLD (`FENCE_TYPE 1`) with the indoor ceiling, `BATT_ARM_VOLT` (value to agree), battery actions;
  decide `RC_FS_TIMEOUT` against the freeze statistics of Stage 1.
- First in SITL with the existing scenario harness, then on the real aircraft, props off: armed on the
  bench, cut the link, see the controller switch to LAND and disarm by itself; fence and battery checks.
- Files: `ControllerSafety.swift` (values), `app/tools/sitl_run.sh`, `params/`.
- Acceptance: read-back equals intent for every value; SITL suite passes (link cut at 1 m: LAND and disarm;
  fence holds in ALT_HOLD; battery LAND); bench test shows LAND within 2.5 s of the cut and a disarm on the
  ground; the D57 on-ground spin-on time measured and documented.

### Stage 3: Ground-software safety fixes (code, SITL, no flight)
- STOP semantics per Belal's choice (section 9, question 2).
- Stabilize: hidden from flying until Stage 5 proves the hover settings, then expert-only; its "landing" uses
  LAND mode instead of a throttle ramp.
- Mac quit while armed: land and wait, never a forced disarm; Cmd shortcuts blocked in flight.
- iPhone: background task held until LAND is acknowledged; lock, call and termination paths.
- Take-off gate moved into the core (`FlightControl.take()` needs a passing checklist verdict); critical
  checks re-evaluated in flight.
- A refused arm is never queued; an arm after a STOP without a new arm request is disarmed and reported.
- Conflict: refuse to take control while another client is on the bridge; in flight compare the RC values
  the controller reports with what we send and land on a mismatch.
- Data age and link state in the flight snapshot and on screen; warnings above 0.5 s.
- `fly_keys.py`: refuse when the controller is already armed; an unexpected exception lands instead of
  cutting; the K20 SYS_STATUS fix (or retire it from flying: decision).
- Logging moved off the flight path.
- Files: `Q450Core/Flight/*`, `Preflight.swift`, `FlyView.swift`, `TouchFlyView.swift`,
  `Q450CockpitApp.swift`, `OutboundLog.swift`, `ground/fly_keys.py`, tests.
- Acceptance: one test per item; the SITL suite (link loss, conflict, quit, background, re-arm, STOP)
  passes on Mac and in the iOS Simulator; the Python and Swift parity tests stay green.

### Stage 4: Measurement foundation (analytics core)
- Record what already arrives: attitude with yaw and rates, heading, ATTITUDE_TARGET, SERVO_OUTPUT_RAW 1-4,
  SCALED_PRESSURE with temperature, compass vector, LOCAL_POSITION_NED z/vz, EKF_STATUS_REPORT flags and
  variances, SYS_STATUS load and drops, RC_CHANNELS echo, per-message sequence gaps, data age, every command
  sent, settings at arming (`MOT_THST_HOVER`, options).
- Record app flights at 10 Hz or more (K27).
- Parse onboard logs in the core (DataFlash FMT format): ATT, RATE, CTUN, BARO, MAG, VIBE, RCOU, XKF, ERR,
  MODE, EV.
- Analyses with a confidence label and their data source: height-hold quality (sd, overshoot, period),
  take-off reading jumps, ground offset, yaw drift, attitude bias, command-versus-response lag and gain,
  motor balance (diagonal pairs, yaw I-term), vibration, link quality, failsafe and mode events with reason,
  uncommanded movement (attitude, height, yaw only). Horizontal drift is shown as "not measurable" unless
  a valid position exists.
- Before/after comparison tied to calibration and parameter events; charts; Markdown and CSV export.
- Truth protocol for flights: video against a vertical tape (height) and a floor grid (drift), with times
  entered next to the record.
- Files: `FlightRecord.swift`, `FlightRecorder.swift`, `FlightAnalytics.swift`, new `DataFlash/`,
  analytics views, tests with fixture logs.
- Acceptance: the parser reads every log of Stage 1; the analyses reproduce this study's numbers on the
  same CSVs within stated tolerances; no figure is shown without source and confidence.

### Stage 5: Stable hover
- Parameters (approval): `MOT_THST_HOVER` to about 0.26 then learned; `MOT_BAT_VOLT_MAX/MIN 12.6/9.9`;
  hover learning not saved during payload flights.
- Barometer: open-cell foam and the canopy from the existing design (decision: passive parts).
- Hold design: when the pilot gives no height command the app sends a centred stick and lets ALT_HOLD hold;
  a new height is a bounded climb segment with a dead band, not a continuous correction; the ceiling comes
  from the controller fence (Stage 2) plus the app's soft limit.
- Stick shaping: proportional horizontal and yaw commands with ramps and expo instead of fixed taps;
  release returns smoothly to centre; ArduPilot's own input smoothing (`ATC_INPUT_TC`) is used, not
  duplicated.
- Level: checked on a surface verified with a spirit level; recalibrated only if the error exceeds 0.3 deg
  (through Stage 6).
- Flight tests, each approved: T1 30 s hands-off hover at 1.0 m; T2 steps of +/-0.3 m; T3 30 s yaw hold;
  T4 drift over a floor grid, 3 x 20 s; onboard logs downloaded after each session.
- Proposed acceptance (to be confirmed by Belal): video height within +/-0.15 m for 90 % of T1; reading sd
  <= 0.08 m; step overshoot <= 0.10 m, settled in 3 s; take-off reading jump <= 0.3 m; heading change
  <= 10 deg in 30 s; hands-off mean roll/pitch within 0.3 deg; drift rate at least 50 % lower than the Stage 1
  baseline and without a repeatable direction; no link freeze > 0.5 s in a 3 min hover.

### Stage 6: Calibration and health centre (wizard)
- Read-only health first: sensor IDs and health bits, EKF flags and variances, gyro bias and accel noise at
  rest, level check, barometer noise and drift at rest, compass magnitude, last-flight vibration and motor
  balance; battery internal resistance shown as not available (no current sensor).
- Guided ArduPilot routines, never home-made ones: accelerometer 6-point, level, gyro, barometer zero,
  onboard compass calibration (outdoors). CompassMot is explained as not recommended without a current sensor.
- Each run: preconditions (disarmed, still, props off where needed, level surface, outdoors for the compass),
  parameter snapshot, run, results (offsets, fitness), pass/fail thresholds from the documentation, diff
  after, reboot instruction, record; a calibration permit separate from the flight and safety permits, one
  approval per run.
- Recommendations from measured symptoms with evidence and confidence; nothing applied automatically.
- Acceptance: each routine run in SITL first; on the aircraft only with approval; before/after numbers in
  the record; tests for the threshold logic and the permit.

### Stage 7: Filters and tuning (conditional; flights needed)
- One 1-2 min hover with the batch sampler on; offline spectrum; throttle-based harmonic notch; spectrum
  checked before/after.
- Tuning preparation per the ArduPilot "setting up for tuning" page (filters, acceleration limits for 10"
  props).
- AutoTune outdoors only, calm and open, after Stage 5 and the notch, ideally with GPS; AeroDeck shows
  readiness and monitors, Belal decides and flies.
- Acceptance: noise peak reduced at least 10 dB; rate step response from `RATE` logs within agreed overshoot.

### Stage 8: iPhone completion
- iOS Simulator against SITL, then the device with props off (K27).
- Joining the aircraft network from the app (Hotspot Configuration: depends on the Apple account, open item);
  otherwise a guided manual join with automatic detection.
- One controlling device at a time, visible on both, with a handover; in-flight detection from Stage 3.
- Touch flying: proportional sticks with expo and dead band, haptics, large LAND and STOP, landscape; live
  height (labelled as a barometer reading), attitude, heading, battery voltage, link quality, warnings.
- Acceptance: SITL suite in the iOS Simulator; on the device with props off: screen lock while armed leads to
  LAND within an agreed time; killing the app leads to the controller's own LAND; a second device is refused.

### Stage 9: Outdoor position hold and position-source architecture (conditional)
- GPS bring-up outdoors, read-only: fix, satellites, HDOP, time to fix; baud change per expert review P20
  (approval).
- Outdoor compass calibration, heading check, interference against throttle.
- `PositionSource` in the core (none, GPS; flow, beacons, vision as future types) with health from the EKF
  flags. Loiter/PosHold offered only while the EKF reports a good horizontal position; the words "position
  hold" never appear otherwise.
- RTL versus LAND decision encoded from profile, fix, home and EKF state (indoors always LAND).
- Acceptance: Loiter held within +/-1.5 m for 30 s against a ground marker on video; RTL scenarios in SITL;
  a test proves Loiter is never offered indoors or without a valid position.

### Stage 10: Architecture and performance
- Measure first: flight-loop timing jitter, CPU and memory over 30 min, UI frame rate, with budgets
  (proposal: loop jitter p99 <= 5 ms at 20 Hz, steady memory, 60 fps).
- Change only what the measurements or the audits point at: `AircraftSession` responsibilities, the 11
  `@unchecked Sendable` types, the 48 `try?` in the core (errors made visible), Release build (K24).
- Acceptance: budgets met and measured; no regression in the test suites.

## 8. Risks and dependencies per stage

| Stage | Depends on | Main risks | Mitigation |
|---|---|---|---|
| 0 | A4 closing | lost work if two sessions edit the same files | one writer; Git |
| 1 | Belal powers the aircraft; his yes to read-only contact | an arming before download overwrites logs | download before any arming; the app refuses to arm until done (proposal) |
| 2 | Stage 1 snapshot; Belal's yes per value | a wrong value grounds or endangers the aircraft | SITL first; read-back; snapshot before for rollback |
| 3 | Stage 0; STOP choice | a new behaviour fails in an edge case | one test per item; SITL suite; parity tests |
| 4 | Stage 1 logs | analyses that look precise but are not | confidence labels; cross-check with this study's scripts |
| 5 | new bottom plate (K18), damage check (K25), Stages 2-4 | flights at low height near furniture | tests over open floor, ceiling fence, LAND as default action |
| 6 | Stages 1, 4 | a bad calibration worsens flight | ArduPilot routines only; snapshot and rollback; approval per run |
| 7 | Stage 5; outdoor site for AutoTune | an unflyable tune, ESC desync | notch first; conservative aggressiveness; Belal flies |
| 8 | Stage 3; Apple account | iOS background limits | controller failsafe is the real protection |
| 9 | outdoor site; GPS fix | RTL climb outdoors; compass errors (toilet-bowling) | profile gating; outdoor compass cal; SITL first |
| 10 | — | rewriting stable code | change only on measured evidence |

## 9. Decisions needed from Belal

1. Approve this plan and its order.
2. **Emergency STOP behaviour** (affects B10):
   - A. Keep it as today: STOP cuts the motors at any height (the aircraft drops).
   - B. **Recommended**: STOP = immediate LAND, and the motor cut is a separate deliberate action (hold or a
     second press). The logs show 12 of 17 cuts in the air were the STOP key, and drops caused the damage.
   - C. STOP cuts only below about 0.3 m or when the aircraft is upside down or hitting something; otherwise LAND.
3. Stabilize in AeroDeck: hidden until Stage 5 proves the hover settings, then expert-only (recommended);
   or removed.
4. Passive parts that are not sensors: barometer foam and the existing canopy, propeller balancing, and the
   power-input capacitor recommended by the expert review and the board documentation. Inside "no new
   equipment" or not?
5. Read-only contact with the aircraft for Stage 1 (Belal powers it, propellers off).
6. Onboard log analysis tool for Stage 1: pymavlink (pinned, LGPL-3.0) now, or wait for AeroDeck's own parser
   (Stage 4).
7. `ground/fly_keys.py`: keep flying with the Stage 3 fixes, or keep it only as a diagnostic tool once
   AeroDeck is proven.
8. A local Git repository for the project (no remote).
9. A4: let it finish and close first (recommended), or stop it and fold its remainder into this plan.

## 10. Documents that disagree (to correct in Stage 0)

- `PROJECT_STATE.md` and `APP_PLAN.md` say link loss = land; with a GPS fix it is RTL (D58, `FS_THR_ENABLE 1`).
- `PROJECT_STATE.md` still says telemetry comes in 0.24 s bursts; measured 0.035 s after D46 (0.06 s on UDP).
- `PROJECT_STATE.md` says "D37 not flown"; the 10:41 flight used it.
- The gamepad is still listed as needed (state, K8, PROJECT_CONTEXT, BUILD_PLAN); B22 dropped it.
- `app/README.md` says the app cannot arm or write and the iPhone cannot fly.
- K7 is marked done although the controller failsafe was never exercised.
- Expert-review items marked accepted were not applied: P7 `FS_THR_ENABLE 3`, P10 battery thresholds, P13
  notch, P14 barometer foam, P20 GPS baud.
- The 17:33 dry run of D60 had propellers fitted, against the bench rule in `CLAUDE.md`.
- D61's Stabilize key of 30 % maps to about 0.18 thrust, below hover.

## Appendix: evidence

- `docs/audit/2026-12-10/logs/`: `loadlogs.py`, `01_overview.py` ... `08_gain.py`, outputs `table.md` (62 armed
  stretches), `flights.csv`, `analysis.txt`, `events.txt`, `holdloop.txt`, `gain.txt`, charts `*.svg`.
- `docs/audit/2026-12-10/fc/`: `diffparams.py` (snapshot differences), `outbound_ids.py` (message IDs in the
  app's outbound logs: no PARAM_SET on the real aircraft).
- `docs/audit/2026-12-10/docs_audit_report.md`: the full documents audit (inventory, safety history, A4
  overlap, 21 contradictions).
- ArduPilot pages used: radio, GCS and battery failsafe; AltHold; Loiter; EKF sources; non-GPS navigation;
  compass setup (advanced) and calibration; accelerometer calibration; vibration; harmonic notch; batch
  sampling; AutoTune; setting up for tuning; Matek F405-TE board page.
