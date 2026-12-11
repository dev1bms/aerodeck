# Stage 2: controller-side protection, checked in SITL (2026-12-10)

Companion to `docs/AERODECK_STABILITY_STUDY.md` (Stage 2) and `docs/AERODECK_DATAFLASH_FINDINGS.md`. Simulator only:
nothing was sent to the aircraft and no parameter of the aircraft was changed. Approved by Belal: "نعم، ابدأ المرحلة 2
على المحاكي".

## 1. Method

- ArduCopter 4.7.3 SITL (`~/ardupilot`, the build of D57), quad model, one fresh simulator per scenario (memory
  wiped), real-time speed. Behaviour settings of the real aircraft from `params/2026-12-08_before_level.param`
  (failsafes, pilot, landing, EKF sources, battery thresholds, fence and avoidance; same rule as
  `app/tools/sitl_run.sh`), no RC receiver (`SIM_RC_FAIL 1`), EKF on one IMU (`EK3_IMU_MASK 1`, as the aircraft),
  one compass. "Indoor values" = AeroDeck's Indoor profile (D65): `FS_THR_ENABLE 3`, `FS_GCS_ENABLE 5`,
  `FENCE_ENABLE 1`, `FENCE_TYPE 1`, `FENCE_AUTOENABLE 0`, `FENCE_ALT_MAX 1.7`, `FENCE_MARGIN 0.5`, `FENCE_ACTION 2`.
- Driver: `firmware/tools/sitl_stage2.py` (ground station stand-in: RC overrides 10 Hz, heartbeat 1 Hz; a link cut =
  both stop; talks only to 127.0.0.1). Results from the simulator's own DataFlash log, with the true simulated
  aircraft (SIM/SIM2 records) against what the controller believed: `docs/audit/2026-12-10/sitl_stage2/report.py`;
  records `*.json`; chart `chart_sitl_stage2.svg`; logs `~/ardupilot-logs/stage2/<scenario>/`.
- 22 scenarios, all completed. Limits: the simulated quad is not the Q450 (hover at ThO 0.39 and 28.6 A, not 0.30);
  its barometer has no propeller-wash error; the Earth field is 579 mG (about 440 mG here, horizontal part similar,
  235 vs 255-286 mG); gyro drift is not modelled; the accelerometer error in section 2.5 is a proxy, not clipping.

## 2. Results

### 2.1 Link loss (study W1, K22)

| Scenario | Values | What the controller did (true height) |
|---|---|---|
| Hover 1.3 m, cut, no GPS | current | radio failsafe 0.94 s after the cut, LAND (holds about 4 s, then 0.5 m/s), disarmed 10.2 s after the cut |
| Hover 1.3 m, cut, GPS fix | current | radio failsafe 0.93 s, **RTL: climbed from 1.31 to 3.81 m in 4 s** (towards `RTL_ALT_M` 15 m); the GCS failsafe at 5 s switched it to LAND; disarmed after 19.2 s |
| Hover 1.0 m, cut, GPS fix | indoor | LAND 0.99 s after the cut, no climb, disarmed after 9.4 s |
| Hover 1.0 m, cut, no GPS | indoor | LAND 0.93 s after the cut, disarmed after 9.5 s |

With today's values a GPS fix indoors (near a window) turns a link loss into a 2.5 m climb before anything else
acts: in this room (D60 hit the ceiling at about 2.0-2.2 m of barometer height) that is a ceiling strike. The indoor values remove it.

### 2.2 Altitude fence (study W3, D60)

| Scenario | Values | Result |
|---|---|---|
| ALT_HOLD, full climb stick for 8 s | indoor | stopped at **1.21 m** (fence 1.7 - margin 0.5 = 1.2 m) and held |
| Stabilize, stick held just above hover (D60-like) | current | 24.5 m in 11 s: nothing limits it |
| same | indoor | fence breached at 1.84 m after 2.2 s, LAND, but the aircraft **kept rising to 4.26 m** |

The fence is a real ceiling only in height hold; in Stabilize it acts after the climb is already too fast to stop
under the ceiling. Stabilize stays out of indoor flying (plan, F3).

### 2.3 Link cut while armed on the ground (D57)

| Mode | Result |
|---|---|
| ALT_HOLD, stick low | "Radio Failsafe - Disarming" **0.92 s** after the cut |
| Stabilize, 13 % throttle | LAND instead of disarm, motors kept turning **3.8 s**, disarmed **6.6 s** after the cut (D57's 6.3 s reproduced) |

### 2.4 Short link freezes and battery

- Freezes in hover (ALT_HOLD, indoor values): 0.6 s and 0.9 s pass unnoticed; **1.2 s triggers the radio failsafe
  (after about 0.9 s) and LAND**, which stays LAND after the link returns ("Radio Failsafe Cleared"). With the indoor
  values a false trigger is a landing, not a climb. Onboard log 7 (app, UDP): 126 armed seconds, median 20 packets/s,
  no second under 15 packets/s; the 1.1-1.8 s freezes were the TCP era. Keep `RC_FS_TIMEOUT 1`.
- `BATT_ARM_VOLT 11.4`: arming refused at 11.2 V ("Battery 1 below minimum arming voltage"), accepted at 12.4 V. In
  hover at 10.3 V: battery failsafe and LAND after 10.2 s (`BATT_LOW_TIMER 10`), landed and disarmed.

### 2.5 Accelerometer error during LAND (K33, the 10:41 runaway)

Proxy: +3 m/s^2 added to the vertical accelerometer while landing at 0.25 m (the controller then believes it is
falling), indoor values.

| Error | Settings | True height reached | End |
|---|---|---|---|
| 6 s | indoor | **125 m**, ThO 1.0 | never landed; fence breached 7 times, no effect (already in LAND) |
| 1.5 s | indoor | **10.4 m** | came back and hit the ground at 2.7 m/s |
| 1.5 s | + `EK3_ALT_M_NSE 1.0` | 8.5 m | hit the ground at 2.9 m/s |
| 1.5 s | + gate 1000 and NSE 1.0 | 8.4 m | hit the ground at 2.8 m/s |
| 6 s | gate 1000 / NSE 1.0 / both | 45 / 47 / 42 m | stopped by a forced disarm in the simulator |

No parameter of 4.7.3 stops this: the fence's action is LAND (already in LAND), the crash check needs a lean over
15 deg, the vibration failsafe only changes gains, and the EKF settings only shave 2 m. The proxy is harsher than real
clipping in one way (it lasts) and milder in another (real clipping also corrupts attitude); at 10:41 the real
estimate ran 4 m off and asked for full throttle, held down only by the payload and the yaw saturation. The remedy
is on the aircraft and in the procedure: no impacts (fence, no Stabilize, no payload), a firm and vibration-isolated
controller mount, and STOP after any crash or tip-over on the ground while the link is alive (study section 9 Q2).

### 2.6 Indoor heading (K30; real interference: slopes of onboard log 7 flight #7, about 470 mG at hover)

| Option | True rotation in 24 s hover, no yaw command | Heading error vs truth |
|---|---|---|
| no interference (reference) | +0.8 deg | constant offset only |
| **compass as now, interference as measured** | **+138 deg** | up to 151 deg; 2 x "ground mag anomaly, yaw re-aligned" (as in the real logs) |
| **A: `COMPASS_USE 0`, `EK3_SRC1_YAW 0`** | -0.6 deg | constant 7 deg offset, no jumps (simulated gyro has no drift) |
| **C: `COMPASS_MOTCT 1`, fitted at hover** | +0.3 deg | equal to the reference |

Real aircraft, what C would leave (fit residual of the onboard logs, `dataflash/compass_residual.py`): app flights
median 2-3 deg, 95th percentile 6-8 deg; the payload flight median 6 deg, 95th percentile 23 deg. In-sample fit,
so optimistic, and the slopes must be measured again after the module is fixed (K28).

## 3. Proposed values (nothing written; Belal's yes per item)

| Parameter | Now | Proposed | Why (evidence) |
|---|---|---|---|
| `FS_THR_ENABLE` | 1 (RTL) | **3 (LAND)** | 2.1: no RTL climb indoors |
| `FS_GCS_ENABLE` | 5 | 5 (keep) | already LAND |
| `FENCE_ENABLE` / `FENCE_TYPE` | 0 / 7 | **1 / 1** | 2.2: ceiling in height hold, arms without GPS |
| `FENCE_ALT_MAX` / `FENCE_MARGIN` | 100 / 2 | **1.7 / 0.5** | stops at 1.2 m; D60 hit the ceiling at about 2.0-2.2 m barometer height |
| `FENCE_ACTION` | 1 | **2 (LAND)** | never RTL indoors |
| `FENCE_AUTOENABLE` | 0 | 0 (keep) | always on |
| `BATT_ARM_VOLT` | 0 | **11.4** | 2.4: no take-off on a half-empty pack (3.8 V per cell at rest) |
| `RC_FS_TIMEOUT` | 1 | 1 (keep) | 2.4 |
| `COMPASS_USE` / `EK3_SRC1_YAW` | 1 / 1 | **0 / 0 indoors (option A)** | 2.6; only after K28, because with the compass unused its arming check is skipped (`AP_Arming.cpp:625`) and the broken module would no longer block arming; gyro drift to be measured on the bench |

Not proposed: `EK3_HGT_I_GATE`, `EK3_ALT_M_NSE` (2.5: small gain, and more barometer trust passes the propeller-wash
error of F4 into height hold); `PILOT_SPD_UP` 2.5 m/s is fast indoors but belongs to Stage 5.

How they would be written: the first eight through AeroDeck's safety settings (D65: confirmation, read-back, old
values kept); `BATT_ARM_VOLT`, `COMPASS_USE`, `EK3_SRC1_YAW` are outside its list of nine, so with
`firmware/tools/mav_params.py set` (each write read back). Parameter protocol: snapshot before, Belal's yes, write,
read back, snapshot after, decision recorded. Then the bench test, propellers off: armed in ALT_HOLD, cut the link,
expect disarm in about 1 s (2.3); fence and battery are checked by reading the values back.

## 4. Effect on the other stages

- Stage 3: Stabilize out (2.2, 2.3); STOP semantics should keep an immediate cut for a crash on the ground (2.5); a
  ground-side watchdog comparing the barometer with the EKF height can warn or STOP while the link is alive (idea,
  Belal's decision).
- Stage 5: no payload until margin (F7); controller mount and vibration isolation checked (2.5).
- Stage 9: outdoors needs the compass: mast (B) plus a new interference fit (C) and an outdoor calibration.

## 5. Writing the approved values (B28), in this order

Approved by Belal on 2026-12-10 ("نعم، أوافق"), to be done after his Stage 1 checks. Failsafe first: propellers
off for every step; the battery plug is the stop; nothing in these steps arms the aircraft.

1. Belal: propellers off, K28/K29/K31 done, battery in. Find the bridge: `python3 ground/find_drone.py`.
2. Health, read only: `python3 firmware/tools/mav_params.py HOST health`. Go on only if compass and GPS are present
   and healthy (the arming check of the compass is skipped once `COMPASS_USE 0` is written, so this is the last
   point where a broken module shows).
3. Snapshot before: `python3 firmware/tools/mav_params.py HOST dump params/<date>_before_stage2.param`.
4. Write, each value read back: `python3 firmware/tools/mav_params.py HOST set $(grep -v '^#' params/2026-12-10_stage2_indoor.set)`.
   Any "FAILED" line: stop, restore from the snapshot, report.
5. Belal power-cycles the aircraft; then health again and a snapshot after
   (`params/<date>_after_stage2.param`); the diff of the two snapshots must show the nine names with the new
   values, and otherwise only counters and learned values (statistics, gyro offsets).
6. Bench test, propellers off, only with Belal's yes for that test (it arms the motors): arm in ALT_HOLD with the
   stick low, cut the link (close the app), expect "Radio Failsafe - Disarming" within about 1 s (2.3). Then the
   onboard log is read for the record.
