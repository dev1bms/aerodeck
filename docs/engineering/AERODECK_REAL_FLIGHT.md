# AeroDeck from the first real flight (B32) - working document

Companion of the brief `docs/BRIEF_AERODECK_REAL_FLIGHT.md` (Belal, 2026-12-11, kept verbatim). Decisions: D79 onwards in
`docs/DECISIONS.md`. Flight analysis it builds on: `docs/audit/2026-12-10/first_hover/README.md` (D78).
Ground rules from the brief: no new sensor or device, no controller parameter change, no flight until the mechanical
damage is repaired and readiness is checked. Stage ledger: `app/.fablize/` (R1-R6; the finished A4 ledger is archived
in `app/.fablize/archive-A4/`).

Sources used below: onboard log `logs/onboard/2026-12-10_flight/log_005.bin` (DataFlash, 400 Hz attitude, 10 Hz PSCD),
the app's record `logs/ground/2026-12-10_flight_mac/2026-12-10_233140.csv` (about 20 Hz), onboard logs 5-7 of
2026-12-10 (`logs/onboard/2026-12-10/`). App time t = onboard time - 1598.5 s.

## R1 Altitude protection

### What went wrong (K39)
The app stopped a climb by the **measured** height (indoors the raw barometer, median of five readings: see "Where the
heights come from" below). In B32 the measured height reached the app 0.3-0.6 m behind the controller's target, so the climb was never stopped: with a 1.2 m ceiling the controller's target reached 1.61 m and the
estimate 1.54 m.

### Reproduced before the fix
The test bench (`DirectBench`, `Tests/Q450CoreTests/DirectControlTests.swift`) had no lag: the aircraft was where it was
told at once, so every earlier ceiling test passed. It now lags as B32 did: ALT_HOLD moves its target at the asked rate,
the aircraft follows with a 0.75 s first-order lag, and the height reaches the app 0.5 s late. Optional: uplink delay
(commands reach the controller late), barometer noise, an estimate that slides.

Five new tests, run on the old code first (2026-12-11 00:08): **all five failed**, the 14 older tests passed.

| Scenario (ceiling 1.2 m unless said) | Old code: target / aircraft max | Fixed: target / aircraft max |
|---|---|---|
| Stick held up 9 s, lag 0.75 s + 0.5 s report | 1.40 / 1.40 m | 0.96 / 0.96 m |
| B32 as flown: w held 2.8 s | 1.36 / 1.36 m | 0.96 / 0.96 m |
| + uplink delay 0.3 s and ±0.1 m barometer noise | 1.59 / 1.57 m | 1.09 / 1.09 m |
| + the estimate slides 0.05 m/s low | 1.69 m target | 0.98 m target, aircraft 1.49 m (the slide alone) |
| Ceiling 0.7 m, take-off 0.6 m | 0.79 m target | 0.48 m, and the take-off hands over |

### The fix (D79)
`AskedHeight` (`Sources/Q450Core/Flight/AskedHeight.swift`): the sum of the climb rates the app asked for since
take-off, the height ALT_HOLD is heading for. A climb stops when the higher of the asked and the measured height comes
within 0.6 s of climb plus 5 cm of the ceiling. It is open-loop on purpose (a sliding barometer cannot move it), reset on
the ground, and handed back to the measured height after 3 s with nothing asked and no measured climb. A take-off that the
ceiling ends hands over to the sticks. The note says how far it is still rising ("climb stopped, still rising to about
1.0 m"). Rules that go down (over the ceiling, low: landing) still use the measured height.

Replayed on the real B32 numbers: see R2 (replay test).

What it cannot do: if the barometer slides, the controller holds a wrong height and so does the app; no sensor on board
can tell. The ceiling stays a limit, not a guarantee (the drifting-estimate test keeps that visible).

### Why the climb showed 0.69 m/s when the app asked for 0.40 m/s
Read from PSCD (the controller's vertical position controller, 10 Hz) and XKF3:

1. The app asked for 0.40 m/s, no more: the controller's *desired* climb (PSCD.DVD) peaked at 0.40 m/s (stick 1760,
   THR_DZ 100, PILOT_SPD_UP 1.0).
2. The controller's *target* climb is desired + PSC_D_POS_P (1.0 /s) x its height error. The height error grew to 0.30 m,
   so the target reached 0.40 + 0.30 = 0.70 m/s (t 1615.3: DVD 0.40, error 0.30, TVD 0.70; the same sum holds at every
   row). CTUN's 0.69 m/s is this target.
3. The error grew because the controller's own estimates disagreed. Over 1613.6-1615.6 s its vertical speed integrates
   to +1.03 m, while its height estimate rose +0.58 m and the barometer +0.77 m. The barometer innovation stayed at
   -0.26 to -0.46 m through the climb (the barometer kept disagreeing with the inertial prediction). The velocity
   loop drove the estimated speed to 0.68 m/s; the height followed at about 0.3-0.4 m/s.
4. So 0.69 m/s is the controller catching up with a height that lagged its speed, not a faster climb asked by the app.
   What actually moved the aircraft is somewhere between the barometer's and the accelerometers' account: no third
   height source on board can say which. Likely contributors (not separable with these sensors): propeller wash and
   ground effect on the barometer (it read 0.17 m *down* during spool-up, and the app's height swung 0.66 → 0.14 m in the
   2 s after take-off while the controller held), and accelerometer bias under vibration (Z about 3.8 m/s²).
   The ground-effect compensation is on (GND_EFFECT_COMP 1). No parameter was changed.

### App ceiling and controller fence, apart
Read from the controller (B32 PARM): FENCE_ENABLE 1, FENCE_TYPE 1 (altitude), FENCE_ALT_MAX 1.7 m, FENCE_MARGIN 0.5 m,
FENCE_ACTION 2 (land), AVOID_ENABLE 3.

- **App ceiling 1.2 m**: AeroDeck stops asking to climb (by the asked height, D79). Only while the app runs.
- **Controller fence 1.7 m**: in height hold the controller limits the climb from 1.2 m (AC_Avoid) and lands above
  1.7 m, both by the **raw barometer** indoors (see below), not by the estimate it holds height with. In B32 the
  barometer stayed under 1.2 m through the climb (one 1.24 m spike at lift-off) and only passed it from 17.9 s, up to
  1.60 m, while the estimate had already passed 1.2 m by 0.34 m. Works without the app; as a limit it is as good as the
  barometer, which propeller wash moves by tenths of a metre.

`HeightLimits` (`Sources/Q450Core/Flight/HeightLimits.swift`) builds both from the profile and the parameters **read
from the controller**; the pre-flight row "Height limits", the Fly screen and Place and limits show them as two values.
If the app's ceiling were above the controller's stop, `appAboveController` flags it.

Tests: `HeightLimitsTests` (3), `DirectControlInTheLoop` (+5). Full suite 2026-12-11 00:24: 230 tests in 40 suites pass.

### Where the heights come from (found while doing R2; changes how every height below reads)
Indoors there is no GPS, so the controller has no EKF origin. ArduPilot 4.7.3 (source at d9c5097):
`AP_AHRS::get_relative_position_D_home` then falls back to `-baro.get_altitude()`, the **raw barometer**.
- The height the app receives (GLOBAL_POSITION_INT.relative_alt) is that raw barometer. B32 at lift-off: the app read
  0.33 → -0.63 → 0.78 → 1.24 → 0.66 → 0.12 m in 0.6 s, exactly the onboard CTUN.BAlt (-0.67, 0.74, 1.20, 0.62, 0.08),
  while the controller's own estimate CTUN.Alt rose smoothly 0.29 → 0.63 m.
- The climb rate the app receives (VFR_HUD.climb) is the EKF's. So the app's height and climb rate come from different
  estimates, and disagree whenever the barometer is disturbed.
- The controller's fence uses the same raw barometer (FENCE_ALT_MAX_TP 1 = above home → AC_Fence::get_alt_in_frame_m →
  get_relative_position_D_home), both for the climb limit (AC_Avoid) and for the breach that lands. Only height hold
  itself flies by the EKF estimate.
- The flight loop already takes the median of the last five heights, so single spikes do not move it; a slow
  barometer error does (B32: 0.14-0.17 m for 2 s while the estimate said about 0.6 m).

Options for later, none taken (they need Belal's decision): DEV_OPTIONS value 2 (bit 1; earlier written "bit 2", corrected 2026-12-11 in K43) makes VFR_HUD.alt the EKF height (a
parameter change); SET_GPS_GLOBAL_ORIGIN would give the EKF an origin (changes the controller's state, and its effects
indoors need a SITL study first); a downward rangefinder (excluded: no new device).

## R2 Flight analytics and replay

- `FlightReview` (`Sources/Q450Core/Flights/FlightReview.swift`, D81) reads a flight record and reports, each line marked
  *read* (straight from the record) or *worked out* (a model or a threshold): asked height against the barometer (the
  D79 model), every climb asked for and what followed (rate asked, rate reported, height gained, delay), every lean
  asked for and the attitude reached, motor outputs near or at the top (1800 / 1900 µs) with the spread between
  motors, impacts (vibration at least 4 times the flight's median and 20 m/s²; tipped over afterwards), the barometer
  disagreeing with the climb rate over a second (0.3 m), and abnormal readings (height jumps, battery steps).
- It shows on the Flights screen ("Flight review" card) and in the Markdown report ("## Review").
- Records now carry the climb asked for, the lean and turn asked for, and the barometer height (direct-control logs).
- **Replay tests** (`Tests/Q450CoreTests/ReplayTests.swift`) use the real record of B32 (app record, take-off to the
  crash, 228 rows, `Vectors/flight_b32_app.csv`; no addresses, no position):
  - the old ceiling rule never fired during the real climb; the D79 rule stops it at about 15.9 s with the asked height
    at 0.9 m and the barometer under 0.5 m, and the asked height settles near 1 m instead of 1.6;
  - the review finds what the onboard log showed: the impact at 19.96 s (onboard 1618.36-1618.40 = app 19.86-19.90, plus
    the telemetry delay; vibration 33 m/s², 6 times the median), M2 rear-left at 1847 µs and 393 µs over the lowest, the
    tip-over, the climb (0.36 m/s asked for 2.6 s, 0.71 m/s reported), the asked height 0.80 m ahead of the barometer at
    15.9 s, the barometer jumping 5 times by up to 1.41 m at lift-off, the right lean (full command, 5.5°).

What it cannot see: the app samples telemetry at 5-20 Hz (motor outputs about 5 Hz), so fast events fall between
samples. In B32 the record holds M2 at 1847 µs at 19.96 s and nothing between 20.12 s and the disarm; the onboard log
shows M1 and M4 at maximum (1949 / 1944 µs) and the roll at 24-32° in that gap (1618.49-1618.69). The onboard log stays
the reference for anything faster than about 0.2 s; the review says where to look, not everything that happened.

## R3 Safety and emergency handling (review)

What acted in B32: Belal's STOP came 0.3 s after the impact (onboard: impact 1618.36-1618.40, disarm 1618.69) and was
the fastest protection there was. The controller's crash check (FS_CRASH_CHECK 1) needs 2 s of large angle error; the
app's tilt cut needs 35° (20° below 0.3 m); the app's vibration rule needs over 60 m/s² for 1 s (B32 peaked at 45).

| Rule (FlightLoop) | Height it uses | Risk from a wrong barometer height | Evidence | Verdict |
|---|---|---|---|---|
| STOP: tilt (35°, or 20° below 0.3 m) | median barometer | a low reading in the air lowers the limit to 20° | B32: 0.14 m read at about 0.6 m for 2 s; gentle flying leans 6° at most | keep: 20° in the air is already out of control |
| STOP: no lift (motors over 50 % below 0.3 m) | median barometer | a low reading in the air at over 50 % output cuts the motors in the air | B32 hover 27-30 %; over 50 % in the air needs a fast climb, a low battery or a strike | **risk**: proposal P1 |
| LAND: height data lost | freshness only | none (lands) | | keep |
| LAND: 0.5 m over the ceiling | median barometer | a high reading lands early (safe direction) | lift-off spike reached 1.24 m raw, median 0.78 | keep |
| LAND: low (asked descent under 0.25 m) | median barometer | a low reading starts LAND early: it descends at the controller's rate and lands | B32 hf 0.14 m in the air | keep (safe direction) |
| STOP: touchdown (vibration over 20 after 0.7 s of LAND, below 0.5 m or after 4 s) | median barometer | the height gate is weak (barometer), so the vibration does the work | clean flight 5-8 m/s², B32 impact 33-45 | keep: over 20 in the air means a strike |
| STOP button | none | cuts at any height, on purpose (Stage 3 semantics) | B32: right call, aircraft already tumbling | keep |

Loss of one motor: a quadcopter cannot hold attitude on three motors and ArduCopter has no recovery for it (its thrust
loss check warns and boosts only). The only useful response is to cut the motors quickly, as Belal did. An automatic
"impact cut" in the app (vibration and saturation together) would act 0.2-0.5 s after the impact (the app's telemetry
rate), no faster than the pilot, and could cut on a false reading: proposal P2, not recommended now.
Without the app: radio failsafe lands 1 s after the last command; the fence lands above 1.7 m (raw barometer); crash
check disarms after 2 s.

Proposals (need Belal's decision; the touchdown, no-lift and tilt rules are shared with `ground/fly_keys.py` and checked
against 47 recordings of it, so any change goes to both):
- **P1** no-lift cut only before the aircraft has been seen airborne (take-off not yet done and the barometer never
  over 0.3 m since arming).
- **P2** automatic impact cut: not now (see above).
- **P3** show the controller's estimate instead of the raw barometer, by one of the options in R1 (a parameter or a
  command: Belal's decision).

## R4 Motion smoothing study

Measured in B32 (app record): a full lean command gave 5.5° of roll (limit `tilt` 6°), half of it 0.4 s after the
command; a 71 % left command gave 4.2°. The shaping in the app (`StickShaper.horizontal`): dead band 0.06, expo 0.35,
0 → full in 0.45 s, back to centre in 0.25 s; ArduPilot smooths again (ATC_INPUT_TC). The right lean (17.3-18.8 s) was
commanded (cmd_roll up to 1.0 for 1.1 s), and the aircraft drifted right after it: ALT_HOLD holds level, not position.

What the present sensors allow: nothing measures horizontal speed or position indoors (no GPS, no optical flow), so the
app cannot stop a drift or hold a place, and will not claim to. What it can do:
- **S1** gentler lean indoors: lower `tilt` (6° → 4°) and a slower rise (0.45 → 0.7 s): less speed built up per tap.
- **S2** counter-lean on release ("brake"): after a lean, a short opposite lean of the same size and length would cancel
  the speed the lean built, on the assumption that the speed came only from the lean (open loop; wrong under air
  currents or a tilted level). Possible, honest only if shown as an estimate; needs SITL tuning.
- **S3** slower return to centre (0.25 → 0.4 s): smoother, but longer stopping.
- **S4** (controller) ATC_INPUT_TC larger: smoother attitude, but a parameter change (not allowed in this brief).
None is built yet: they change how the aircraft feels, so Belal picks (S1 is the smallest and the easiest to undo).

## R5 Motor balance analysis

### A labelling error, corrected (D80)
The motor outputs in every record are outputs 1-4. Since the remap of 2026-12-07 (SERVO1-4_FUNCTION 35/34/36/33, in the
PARM of all four logs) they drive **M3, M2, M4, M1**. The app's MotorBalance, its motor bars (Flights and the live Fly
screen) and `docs/audit/2026-12-10/dataflash/hover.py` read output n as motor n. With that error a yaw imbalance
looks like "the rear motors work harder"; that is how K31 (centre of gravity behind, move the battery forward) came
about. Fixed: records carry the map read from the aircraft, the analysis and the bars put outputs in motor order (or
name outputs when the map is unknown), hover.py reads SERVOn_FUNCTION from the log.

### The numbers, in motor order (hover.py, steady hover)
| Flight | M1 FR (CCW) | M2 RL (CCW) | M3 FL (CW) | M4 RR (CW) | CCW-CW | front-back | right-left | yaw I |
|---|---|---|---|---|---|---|---|---|
| log 5 (payload, 2026-12-10) | 1750 | 1774 | 1728 | 1724 | +36 µs (4.9 %) | -1.3 % | -1.9 % | +0.029 |
| log 6 (payload) | 1739 | 1755 | 1649 | 1655 | +94 µs (13.5 %) | -1.6 % | -0.7 % | +0.030 |
| B32 before the impact | 1549 | 1570 | 1498 | 1496 | +62 µs (11.8 %) | -1.8 % | -2.1 % | +0.029 |
(log 7 had no steady hover.)

- The centre of gravity is fine: front-back and right-left stay within 2.1 %. K31's battery advice does not hold.
- The yaw imbalance was there **before** the impact, in every flight, with the same yaw I-term: the strike did not cause
  it. M2 is the hardest-working motor in all three (16-24 µs over M1).
- After the impact: no data yet (the flight ended there); the props-off check (K40) gives the first "after".

### Possible causes (all give the same signature: the controller spends yaw to hold the heading)
1. **ESC response**: the ESCs are generic PWM (MOT_PWM_TYPE 0), so each turns the same pulse into a slightly different
   speed; a calibration that differs between ESCs, or between the CCW and CW pair, gives exactly this. Strong candidate.
2. **Motors**: A2212 1000 KV, cheap; KV and friction vary from motor to motor.
3. **Motor tilt or a twisted arm** (printed arms): a tilt in the turning direction makes a yaw torque (K41).
4. **Propellers**: CW and CCW propellers of different pitch, batch or damage; a propeller slipping on its adapter.
Ruled out by the data: the centre of gravity (above), the compass (in B32 the gyro and the EKF heading agree: 3.1° and
3.1°).

### How to tell them apart with what is here
- Props-off motor run at the same output for each motor, recorded with the iPhone's microphone: the pitch of the sound is
  the speed. A slow motor or ESC shows directly (needs Belal's yes: motors spin).
- Swap the signal leads of two ESCs of the same turning direction (M1 ↔ M2, at the flight controller): if the extra work
  follows the ESC, it is the ESC.
- iPhone Measure → Level on each motor's top, front-back and sideways: a motor not level by more than about 1° in the
  turning direction is a candidate (K41).
- Spin each motor by hand: rough or notchy bearings, a bent shaft (the bell wobbles).

### M1 (front-right), the motor that struck, before any flight
1. Propeller: replace it with a spare of the same type and direction (a struck propeller can crack inside the hub).
2. Bell: spins freely, no grinding, no axial or sideways play; no wobble of the bell or the propeller adapter when spun
   (bent shaft).
3. Mount: the four screws tight, not touching the windings; the arm under it without cracks or whitened plastic.
4. Wires: the three motor leads and their joints at the ESC intact; the ESC not discoloured.
5. Level: the motor top level within about 1° (iPhone Level), like the other three.
6. Props-off run of M1 alone, then all four, at low output: same sound and smoothness as the others (Belal's yes).

## R6 Verification and release (2026-12-11)

| Check | Result | How |
|---|---|---|
| Swift tests | **233 / 233 pass, 41 suites** (65.5 s), after the last change | `swift test` in `app/Q450Core` |
| fly_keys.py vectors (47 loop, 15 drone) | unchanged and passing (inside the 233) | the shared landing / no-lift / touchdown logic was not touched |
| Reproduction before the fix | 5 new bench tests failed on the old code, pass on the new | `DirectControlInTheLoop` |
| Replay of the real B32 record | 2 / 2 | `ReplayB32` |
| SITL, no GPS, climb stick held 8 s against the 1.2 m ceiling | **8 / 8**, highest 0.96 m, LAND near the floor, no STOP | `q450-tool sitl --only ceiling --gps off`; evidence `docs/audit/2026-12-11/sitl_ceiling/` |
| Mac build | BUILD SUCCEEDED, 0.4.0 (5), signature valid | `xcodebuild`, copied to `app/dist/AeroDeck.app` (0.3.0 (4) kept in `app/dist/old (before 0.4.0, D79-D81)/`) |
| iPhone build | BUILD SUCCEEDED (simulator); screens checked in dark mode on the real B32 record | `docs/audit/2026-12-11/screens/` |
| Flight report on the real record | Review section as listed in R2 | `docs/audit/2026-12-11/b32_review/` |
| iPhone 17 Pro install | **0.4.0 (5) installed**, read back from the phone 2026-12-11 (`devicectl device info apps`) | `app/README.md`, device install |

Not done, on purpose: no flight, no arming, no parameter written, no props-off motor run (all need Belal's yes and,
for flight, K40 first). The proposals P1-P3 and S1-S4 are not built (K42-K44).

## After the review: K42 and S1 (Belal's pick, 2026-12-11, "نعم، نفّذهما")

**K42 / P1 (D83).** The no-lift cut (motors over 50 % with the height under 0.3 m) now acts only before the aircraft
has been seen in the air: median height at or over 0.3 m for 0.5 s since arming. Same change in `ground/fly_keys.py`
and the Swift loop. Evidence:
- new recording `loop_hold_4_low_barometer_in_the_air` (barometer 0.5 m low for 2 s at 55 % motor command, in the
  air): the old fly_keys.py, run on it in a scratch copy, cut the motors ("STOP: no lift at 55 %"); the new one lands
  normally with `l`; the Swift loop replays it byte for byte (48 loop recordings, the other 47 unchanged);
- `hold_3_take_off_that_does_not_lift` still cuts; bench tests `aLowBarometerInTheAirDoesNotCutTheMotors` (fails with
  the gate removed, passes with it) and `aTakeOffThatNeverLiftsIsStillCut`.
What still protects in the air: motor output over the limit for 1 s → LAND, vibration over 60 for 1 s → LAND, tilt
cut, STOP. Accepted cost: an aircraft that was in the air and then sits on the floor at over 50 % (the 10:41 case) is
no longer cut by this rule; the motor-limit LAND and the touchdown cut (vibration over 20 while landing) remain.

**S1 (D84).** Indoors the lean is at most 4° (was 6°) and builds up over 0.7 s (was 0.45 s); outdoors unchanged. The
place sets it; app only. Evidence: bench `indoorsTheLeanIsGentlerAndSlower` (4.0° after about 0.7 s indoors, 6.0° after
about 0.45 s outdoors), `thePlaceSetsTheLean`; SITL `--only direct` with the indoor values: peak roll 4.0°, 19 of 19
(`docs/audit/2026-12-11/sitl_k42_s1_direct/`). On the iPhone the lean is not shown as a number (the touch sticks);
on the Mac it is the "Arrow tilt" value.

SITL note: the first `direct` runs failed to take off because the scenario pressed `j` before the app had seen the
arming (the heartbeat comes about once a second); the helpers now wait for the app (`docs/audit/2026-12-11/sitl_k42_s1/`
keeps the failed run).

Tests: 237 / 237 (41 suites). AeroDeck 0.4.1 (6): Mac copy in `app/dist/AeroDeck.app` (0.4.0 kept in
`app/dist/old (before 0.4.1, K42 S1)/`); **not yet on the iPhone** (unavailable when tried, K46).

## K43, the K42 risk tests and S2-S4 (Belal, 2026-12-11: study and build K43, test K42, show S2-S4; no flight, no parameter)

### K43: the controller's own height estimate (D85, D87)

Where it can be read without GPS (ArduPilot 4.7.3 source, d9c5097):
- GLOBAL_POSITION_INT.relative_alt: the raw barometer (no EKF origin, D82). What the app uses today.
- LOCAL_POSITION_NED: **not sent** without GPS (`send_local_position` needs `get_relative_position_NED_origin`, and
  EKF3 `getPosNE` returns false in constant-position mode).
- VFR_HUD.alt: the EKF height the controller holds (`copter.current_loc.alt`, `read_inertia`) **only with DEV_OPTIONS
  value 2** (bit 1, `DevOptionVFR_HUDRelativeAlt`, ArduCopter/defines.h; GCS_MAVLink_Copter.cpp `vfr_hud_alt`); the
  only other DEV_OPTIONS bit (value 1) is ADS-B. Otherwise VFR_HUD.alt reads 0.00 indoors (aircraft and SITL alike).
  Earlier notes said "bit 2": the right wording is value 2.
- VFR_HUD.climb: the EKF climb rate, already read. NAV_CONTROLLER_OUTPUT.alt_error: target minus estimate, a controller
  error, not a height (SITL hovers: mean under 0.02 m).
- AHRS2 altitude is the backup DCM estimate, not the EKF; no ALTITUDE message is sent. SET_GPS_GLOBAL_ORIGIN + home
  would move relative_alt and the fence to the EKF but changes the controller's state and needs a new kind of command
  past the outbound check: not studied further.

Measured in SITL (`q450-tool sitl --only estimate`, `tools/height_sources.py`; the simulator's true height from its own
SIM_STATE, which a real aircraft never sends; DEV_OPTIONS set to 2 in the simulated controller only):

| | raw barometer (today) | the app's median of 5 | EKF (VFR_HUD.alt, DEV_OPTIONS 2) |
|---|---|---|---|
| updates in flight | 10 per s (asked 10) | 10 per s | 10 per s, same message as the climb rate |
| scatter, SITL barometer noise 0.17 m (`K43_BARO_RND=0.3`) | sd 0.16-0.19 m | sd 0.05-0.12 m | sd 0.005-0.026 m |
| delay behind the true height, no noise / with noise | 70 / 160 ms | 270 / 350 ms | 0 / 110 ms |
| barometer 0.6 m too high for 6 s (`SIM_BARO_GLITCH`) | follows it | follows it | follows it within about 2 s; the aircraft itself sank 0.74-0.77 m to keep it |

On the aircraft (B32 onboard log, CTUN.Alt = EKF, CTUN.BAlt = barometer, `docs/audit/2026-12-11/k43_b32/`):
- scatter around a 1 s average while armed: EKF 0.024 m, barometer 0.122 m (5 times smoother);
- updates the app received in the air: height and climb rate about 9 per s (gap median 110 ms, 95 % under 190 ms);
- on the floor before lift-off, motors at idle, the EKF climbed to +0.26 m at 0.10-0.12 m/s while the barometer stayed
  within ±0.14 m (ArduCopter's take-off ground-effect handling ignores barometer readings under the estimate);
- after lift-off the barometer read up to 0.5 m under the EKF for about 3 s and jumped +0.8 m once; they agreed above
  1.3 m. With no true height on the aircraft, which one was right near the floor cannot be said.

Conclusion: the EKF height is smoother and earlier, and it is exactly what height hold flies by; it is **not**
independent of the barometer (a lasting barometer error moves it and the aircraft), and near the floor it can drift
up before lift-off. It needs one parameter (DEV_OPTIONS 2, reversible, changes only what VFR_HUD.alt carries) and no
extra telemetry.

Built (D87): AeroDeck reads DEV_OPTIONS with the other parameters; when it is 2, direct control shows "Controller
estimate" next to "Barometer alone" and logs it (`est_m`); otherwise the row says "not sent (DEV_OPTIONS)", never a
number. No rule acts on it. The aircraft keeps DEV_OPTIONS 0 (not changed).

### K42 risk tests and the refinement (D86)

What K42 (D83) changed, tested against the three versions of `fly_keys.py` (before K42, K42, K42 + D86) on the same
recordings, and in the Swift loop:

| case | before K42 | K42 | K42 + D86 |
|---|---|---|---|
| take-off hovering at 0.2 m at 42 % | no cut | no cut | no cut (bench) |
| take-off held at 0.2 m at 55 % | cut | cut | cut (bench) |
| `hold_3` take-off that never lifts | cut | cut | cut |
| `hold_4` barometer 0.5 m low in the air at 55 % | **cut in the air** | lands | lands |
| `hold_5` barometer +0.6 m on the floor (F4) at 40 %, then held down at 55 % | cut | **never cut** (STOP key after 20 s) | cut |
| `hold_6` hit at 0.6 m, falls at 3 m/s, lies upright at 55 % | cut | **never cut** (STOP key after 20 s) | cut |
| a hit in the air that does not bring it down (vibration 45, 55 %) | - | no cut | no cut (bench) |

D86, in both programs: "seen in the air" also needs the controller's climb rate to have reached 0.25 m/s since arming
(B32: 0.10-0.12 m/s of drift on the floor, 0.50 at lift-off) and the motors at or under the no-lift limit during the
0.5 s; a hit or a fall (vibration over the touchdown level 20, new clipping, or falling faster than 1 m/s) followed
within 2 s by a height under 0.3 m clears it.

SITL (`--only fall`, simulator settings SIM_ENGINE_FAIL / SIM_ENGINE_MUL only): from about 1 m,
- all four motors at 30 %: the aircraft sinks upright and hits the floor at 3.9 m/s 0.53 s later. K42 + D86: "STOP: no
  lift at 66 %" 1.54 s after the floor. K42 alone (same run, `sitl_d86_fall_k42only`): no cut; the 60 % limit asked for
  LAND and the controller disarmed 5.24 s after the floor, the motors at up to 75 % meanwhile.
- one motor stopped: it tips to 45-47° and the tilt cut stops the motors 0.31-0.32 s after the failure, before the
  floor (same with and without D86).

Left as it is: a barometer pushed up on the floor by more than 0.3 m **and** a climb rate of 0.25 m/s or more without a
lift would still count as a lift (not seen in B32 or SITL). Found on the way (not changed, K47): the tilt cut's note
gives the angle after the stop, not the one that tripped it ("STOP: tilt 2 deg" at 45°), in both programs.

### K44: S2, S3 and S4 measured (D88; none built)

SITL `--only smooth` (`docs/audit/2026-12-11/sitl_k44_smooth/`, `tools/smooth_summary.py`): from a hover at about
0.5 m in ALT_HOLD, no GPS, the app's indoor lean (S1: 4°, built up over 0.7 s), a full right (or left) stick held
1 s, then released in one of five ways, each option in its own flight, right and left. The simulator's own velocity
and position (SIM_STATE, metres only) give the truth. With the sticks centred the simulated quad drifts by itself
(0.06-0.15 m/s before each lean, nothing holds its position: as indoors); that drift is measured over the second before the
lean and taken away. A generic simulated quad, not the Q450: the numbers compare the options, they do not predict the
aircraft.

Besides that drift, every flight to the left went on faster than every flight to the right (speed 7 s after the
release +0.12 to +0.30 m/s against -0.18 to +0.01): a slow, steady push towards the aircraft's left of about 0.02 m/s2,
what a level about 0.1° off gives. Taking the mean of the right and the left flight cancels it, so the table gives
that mean, with each side's distance at 7 s to show the spread:

| option (1 s full lean, then) | peak speed | lean reached | distance 3 s after release | distance 7 s after | speed at 7 s | right / left at 7 s |
|---|---|---|---|---|---|---|
| S1 release (now) | 0.47 m/s | 3.9-4.0° | 1.17 m | 1.92 m | 0.13 m/s | 1.40 / 2.43 m |
| S3 return over 0.4 s | 0.51 m/s | 4.0° | 1.27 m | 2.00 m | 0.12 m/s | 1.27 / 2.73 m |
| S2 counter-lean 1.0 s (as long as the lean) | 0.44 m/s | 3.9-4.0° | 0.57 m | 0.65 m | 0.02 m/s | -0.14 / 1.43 m |
| S2 counter-lean 0.6 s | 0.42 m/s | 3.9-4.0° | 0.93 m | 1.43 m | 0.08 m/s | 0.63 / 2.22 m |
| S4 ATC_INPUT_TC 0.2 (simulated controller only) | 0.33 m/s | 3.4-3.5° | 0.79 m | 1.09 m | 0.00 m/s | 0.63 / 1.55 m |

Two flights per option: differences of a tenth of a metre (S1 against S3) are inside the spread; S2 1.0 s and S4
are well outside it. With S1, after the release only air drag slows the aircraft: 0.47 m/s becomes 0.27 m/s after
3 s and 0.13 m/s after 7 s, almost 2 m in all. A first try flew all options in one flight and the app's 60 s time
limit landed it in the fourth (overwritten, not used); a second flew one option per flight without taking the drift
away (`sitl_k44_smooth_drift_not_removed/`, not used: the drift was as large as the effect).

**S1 (now, D84).** Lean 4° over 0.7 s, back to level over 0.25 s after the release.

**S2 counter-lean on release (open loop).** After the release the app would lean the other way by a fixed amount for
a fixed time, worked out from how long and how far the pilot leaned.
- Benefit: the only option that takes speed away instead of building less of it: with a counter-lean as long as the lean the speed is gone 1.4 s after the release and the aircraft stops at about 0.65 m instead of 1.9 m (-66 %); a shorter one (0.6 s) only takes 25 % off.
- Risks: the app does not know the real speed (no position or velocity sensor indoors; it would guess it from the
  stick), so the counter-lean is right only when the guess is: a drift already there, air from a fan or the
  propellers' own wash near a wall, a battery that sags or a level that is a little off all make it too much or too
  little, and too much sends the aircraft back the other way (measured: the same 1.0 s counter-lean stopped one flight and sent it 0.60 m back past its stopping point, and in the other the drift then carried it on to 1.43 m: a push of 0.02 m/s2 is enough to undo it). It is a movement the
  pilot did not ask for, at the moment the pilot expects the aircraft to settle, and over Wi-Fi it arrives late by the
  link's delay. It would be the first time the app moves the aircraft by itself, which the "speed from stick" guess
  cannot justify ("do not infer position or speed beyond what the sensors support").

**S3 slower return to centre (0.25 → 0.4 s).** The app brings the lean back over 0.4 s instead of 0.25 s.
- Benefit: a softer end of the movement (less jerk); app only, reversible in one line.
- Risk: the aircraft stays leaned longer, so it builds more speed and goes farther: measured 0.51 m/s against 0.47 and 2.00 m against 1.92 m at 7 s (no gain; the difference is inside the spread). It smooths
  the attitude, not the drift.

**S4 ATC_INPUT_TC 0.1 → 0.2 (controller parameter).** ArduPilot's "attitude control input time constant" (0.1
"Crisp", 0.2 "Soft"): it shapes every attitude target the controller receives, in ALT_HOLD and LAND alike, from the
app or any other source (`AC_AttitudeControl.cpp`, `attitude_command_model`). The rate loop that fights gusts is not
changed.
- Benefit: softer, more rounded leans that the controller makes itself, whatever the app or a future ground program
  sends: the same 1 s tap reached 3.4-3.5° instead of 4°, the peak speed fell 30 % (0.33 m/s) and the distance at 7 s 43 % (1.09 m); part of that is only that a short tap leans less, so a pilot who wants the same speed holds the stick longer.
- Risks: a parameter on the real aircraft (Belal's yes, back-up and read-back first); on top of the app's own 0.7 s
  build-up it adds more lag between the stick and the lean, so a correction also arrives later (a pilot near a wall
  corrects late); it also softens the controller's own corrections that come in as targets (LAND repositioning). It
  does not change STOP (a disarm).

None removes the drift itself: without a horizontal sensor (optical flow with a rangefinder, or GPS outdoors) nothing in the
app or the controller knows the speed, and "Position Hold" is not offered (Belal's rule). The smallest step with a
measured gain and no new risk is to fly the S1 settings first (K40 before any flight) and to keep the taps short.

### AeroDeck 0.4.2 (7): checks

- Tests: 244 / 244 in 41 suites (`swift test` and the Mac app's `xcodebuild test`); Mac and iOS-simulator builds
  without warnings in the app's own files. 65 flight recordings: the 63 earlier ones unchanged byte for byte.
- SITL on the final code (`docs/audit/2026-12-11/sitl_042_regression/`, `--only direct,ceiling,fall`): 39 of 39.
  Direct control and the ceiling as before (highest 0.96 m under the 1.2 m ceiling); all four motors at 30 % from
  0.33 m: "STOP: no lift at 84 %" 0.11 s after the floor; one motor stopped from 1.05 m: tilt cut 0.22 s after the
  failure at 26°, before the floor (its note again says "tilt 2 deg": K47).
- Mac copy `app/dist/AeroDeck.app` 0.4.2 (7), 0.4.1 kept in `app/dist/old (before 0.4.2, D86 D87)/`. The iPhone has
  0.4.1 (6), built from the 0.4.1 sources and read back from the phone (K46); 0.4.2 is not on it (K48).
- Not seen on a screen: the "Controller estimate" row (it appears only in direct control with DEV_OPTIONS 2, which no
  aircraft or simulator connected to the app had); its value is covered by the bench test.
- Nothing written to the aircraft, no arming, no flight; DEV_OPTIONS and ATC_INPUT_TC were changed only in the
  simulated controller and put back.

## Closing the stability phase (Belal, 2026-12-11)

Belal's decisions (D90): keep S1; S2 and S3 rejected; S4 deferred (K49); fix K47; check DEV_OPTIONS 2 and save its
value before asking to write it; a props-off ground comparison of the estimate; no safety rule uses the estimate before
that; review every automatic motor cut so that a low height reading or a tilt alone is never taken for the floor.

### The automatic cuts after the review (D89)

| cut | when it acts now | signs it needs besides the height |
|---|---|---|
| STOP key / app STOP | the pilot | - |
| tilt, in the air | over 35° (lost control: 4° is the most the app asks indoors) | none: it is no claim about the floor |
| tilt, on the floor | over 20° before the take-off, or after a descent or fall that has just stopped together with an impact or a landing under way | movement stopped + impact or landing |
| no lift (take-off) | motors over 50 %, height under 0.3 m, no lift seen, and no vertical movement for 0.5 s | not moving while pushing; no lift seen (climb 0.25 m/s and 0.3 m for 0.5 s) |
| no lift again after a hit | as above, once a hit or fall, a descent that stopped, and a low height come together | impact + movement stopped |
| touchdown (landing) | vibration over 20 after 0.7 s of landing, the descent stopped, height under 0.5 m or 4 s of landing | impact + movement stopped |
| below the floor (direct control) | estimate 0.7 m under the floor, barometer under 0.5 m, motors at 55 % or more, for 0.7 s without vertical movement | not moving while pushing (indoors estimate and barometer are one sensor, D82) |

Everything else lands instead of cutting: lost link, battery, time limit, the controller's own LAND, height data lost,
over the ceiling, motor output over the limit for 1 s, vibration over 60 for 1 s, sensor or estimator faults (B29).

Evidence: recordings old against new (4 cuts in the air gone, see D89), 67 recordings replayed byte for byte by the Swift
loop, 245 / 245 tests; SITL `--only direct,ceiling,fall` 39 of 39 (`docs/audit/2026-12-11/sitl_d89_regression/`):
upright fall cut 1.48 s after the floor, one motor stopped from 1.07 m: "STOP: tilt 47 deg (limit 35)" 0.26 s after the
failure (the K47 note now gives the angle that tripped it; it said "tilt 2 deg" before).

### DEV_OPTIONS 2 (K50) and the ground comparison (K51)

- The firmware on the aircraft is ArduCopter 4.7.3 commit d9c5097 (`firmware/README.md`), the same source studied:
  DEV_OPTIONS has two bits, value 1 ADS-B processing and value 2 the controller's own height in VFR_HUD.alt; nothing
  else reads it; it is read each time VFR_HUD is sent (no restart). AeroDeck, fly_keys.py and the cockpit read
  VFR_HUD.alt only for the "Controller estimate" row (D87); the climb rate they use is unchanged.
- Original value 0 saved in `params/2026-12-11_DEV_OPTIONS_before_K43.txt` (all seven snapshots agree; not read live:
  the aircraft is off). Writing it is K50, only with Belal's yes.
- `ground/height_compare.py`: read only (reads DEV_OPTIONS, asks for three messages at 10 per s, records); the pilot
  types the true height of each step (lifted by hand, measured with a tape). Checked on SITL
  (`docs/audit/2026-12-11/sitl_k51_height_compare_tool/`): DEV_OPTIONS 0 → "no estimate"; 2 → the three readings at
  10 per s, on the simulated floor barometer scatter 0.18 m against 0.012-0.018 m for the estimate.

### Problems and limits still open when this phase closes

Aircraft and hardware
- Not flyable until K40 (M1 front-right inspected after the B32 strike) and Belal's yes; no flight in this phase.
- K41: the counter-clockwise motors run 4.9-13.5 % above the clockwise ones in every hover, cause not yet told apart.
- No horizontal position or speed sensor indoors: after a 1 s lean the simulated quad goes on for about 1.9 m (D88);
  nothing holds position, and no screen offers "Position Hold".

Height
- Indoors every height the app, fly_keys.py, the ceiling and the controller fence use is the raw barometer (D82):
  tenths of a metre of propeller-wash error (B32: 1.4 m swings at lift-off). The ceiling is not a guarantee.
- The controller's own estimate is smoother (B32: 0.024 against 0.122 m) but follows a lasting barometer error and
  drifted +0.26 m on the floor before B32's lift-off; it is shown and logged only (D87, D90). K50, K51 open.

Automatic cuts (D89)
- The in-air tilt cut at 35° acts at once: a collision that tips the aircraft past 35° cuts it where it is.
- When the climb-rate data stops arriving, the touchdown cut does not act; the controller's LAND disarms by itself.
- After a fall the no-lift cut comes about 0.5 s later than with D86 (motors at up to 66 % on the floor meanwhile).
- The thresholds come from one real flight (B32), the bench models and a generic simulated quad, not from the Q450 in
  flight. The controller's own landed state (K52) is not used yet.

Tests and tools
- The recordings and the bench are models of ALT_HOLD; SITL is a generic quad: they compare behaviours, they do not
  predict the Q450.
- The "Controller estimate" row has not been seen on a screen (it needs DEV_OPTIONS 2).
- The iPhone has 0.4.1 (6); 0.4.2 and 0.4.3 are on the Mac only.
- The link is home Wi-Fi (B32 gaps up to 220 ms): the aircraft's protection is the controller's own failsafes (link
  loss LAND), never the phone or the app.
