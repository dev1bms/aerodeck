# Onboard (DataFlash) log findings, linked to the stability study

Date 2026-12-10, 20:50-21:20. Companion to `docs/AERODECK_STABILITY_STUDY.md` (which stays as delivered);
where a finding here changes a conclusion there, this file says so. Nothing was written to the aircraft:
the controller was read over the bridge (home network, TCP 5760) with read-only log requests, props off,
battery connected by Belal, disarmed throughout.

## 1. What was read

| Log | Size | Boot (wall clock, from arming times matched to ground logs) | Content | Ground log |
|---|---|---|---|---|
| 7 (newest) | 3 245 746 B | about 17:32:38 | 7 armings in Stabilize from the app, incl. **D60** (#7, armed 17:38:56) | `app/build/evidence/a34/2026-12-10_173316.csv`, `_173551.csv` |
| 6 | 712 496 B | about 10:40:45 | the **10:41** ALT_HOLD flight (payload) | `ground/logs/2026-12-10_104123.csv` |
| 5 | 527 996 B | about 10:36:06 | the **10:37** ALT_HOLD flight (payload) | `ground/logs/2026-12-10_103646.csv` |
| 1-4 | 9.0 MB | older (not identified) | not downloaded: Belal stopped the download to save time | — |

Matching: the intervals between armings and the armed durations in each onboard log equal those of the
ground logs within 0.1-1.1 s (ground durations are longer where the ground program kept a stale
"armed" state after the link died, e.g. 131 s on the ground for 12.8 s onboard at 10:37).

Files: `logs/onboard/2026-12-10/log_00{5,6,7}.bin` (sha256 `1610b736…`, `5bfff37f…`, `91f153b3…`; complete,
byte counts equal the controller's list). Tools: `firmware/tools/mav_logs.py` (download, read only, newest
first, re-asks missing pieces), `firmware/tools/df_read.py` (DataFlash reader, no third-party library; checked
on a 7.9 MB SITL log of the same firmware with 0 resyncs). Analysis: `docs/audit/2026-12-10/dataflash/`
(`analyze.py`, `link.py`, `hover.py`, `window.py`, `charts.py`, per-log reports `log_00N.txt`, three charts).

Live check after the download (21:15, passive, SYS_STATUS): disarmed, battery 12.56 V, **compass present but
unhealthy, GPS not detected at all, pre-arm checks failing** (arming is therefore blocked).

## 2. Findings

Confidence: **high** = measured directly in the onboard log; **medium** = consistent evidence, mechanism
not isolated; **low** = hypothesis.

### F1. The compass is unusable in flight: the motor current adds as much field as the Earth's (high)
- Field strength against throttle out (ThO), roll/pitch < 5 deg, heading within 15 deg: per-axis slopes
  X -550…-900, Y +550…+860, Z -1030…-1180 mGauss per unit ThO (r 0.90-0.99) in three separate flights;
  about **450-480 mG at ThO 0.30**, against an Earth field of about 440 mG at rest. ArduPilot's own guide
  treats interference above 60 % of the Earth field as unacceptable.
- 10:37: 556 mG at ThO 0.16, 1 100 mG at ThO 0.70. 17:36 ground run: 400 mG at rest, 260 mG at ThO 0.19.
  Chart: `dataflash/chart_compass_vs_throttle.svg`.
- Effect: "EKF3 ground mag anomaly, yaw re-aligned" in every flight that rose above about 0.5 m (10:37,
  10:41, 17:36, D60), heading jumps of 27-62 deg; in 10:37 with no yaw input the gyro shows **+13 deg of real
  rotation in 6.3 s** while the EKF heading moved -11 deg: the controller turned the aircraft to follow a
  heading the compass corrupted.
- Changes the study: cause #10 (heading) moves from **low to high**, mechanism identified. Any GPS mode
  (Loiter, RTL) is unsafe with this compass placement (study section 6, Stage 9).

### F2. The GPS/compass module stopped working at the D60 crash and is still not working (high)
- D60 log: the compass values freeze at the floor impact (389.9 s), `ERR COMPASS UNHEALTHY` at 390.46 s,
  "PreArm: Compass 1 not healthy" until the log ends. At boot of that log the u-blox was detected.
- Now (new boot): compass unhealthy, GPS not present. Likely cable unplugged or module damaged (it was taped
  on the top plate). Needs a physical check before anything else (study K25 damage check).

### F3. D60 cause confirmed onboard, with a correction of the size (high)
- In Stabilize the stick reached 50 % (PWM 1500) at 386.1 s and ThO stayed at **0.353 = MOT_THST_HOVER**
  for 2.4 s. The aircraft lifted off at ThO about 0.30 (11.9 V), climbed with about 1.4 m/s^2 (thrust/weight
  about 1.14) to 2.2 m/s, hit the ceiling at 387.6 s (vibration 37 m/s^2, 8 clips), then about 0.8 s of contact
  (vibration 14-20 m/s^2, barometer flat at 2.0-2.5 m: inferred), STOP at 388.45 s, floor at 389.35 s, inverted at 390.3 s.
  Chart: `dataflash/chart_onboard_d60.svg`.
- Correction to the study (section 1 item 5 and cause #6): real hover was **about 0.30 at 11.9 V** in this
  log, so mid-stick was about 14 % above hover, not 1.3-1.6 times. A 14 % excess is enough to reach a
  2.4 m ceiling in under 2 s: in Stabilize **no fixed stick value is safe indoors**, whatever the hover value.
- The barometer jumped +2.7 m at lift-off (386.2-386.4 s) while the EKF stayed near 0, and the EKF height
  after the ceiling contact (3.8 m) was an accelerometer artefact of clipping; the barometer showed 2.0-2.5 m.
- MOT_THST_HOVER (learning on) stayed at 0.353 in all three logs: learning did not take payload values.

### F4. The barometer is driven by the propellers' air, even with the aircraft standing still (high)
- 17:33-17:34, aircraft on the floor (vertical acceleration -9.82 +/- 0.11 m/s^2, i.e. not moving), propellers
  spinning slowly (ThO <= 0.08): barometer height median **+0.52 m, up to +0.87 m**.
- The sensor's temperature fell from 43.9 C to 33.1 C within 3 minutes of propeller air, and rose back when
  the motors stopped: the uncovered sensor sits in the airflow.
- Changes the study: cause #2 (height reading errors near the floor) mechanism moves from medium to **high**.

### F5. Both payload flights lost the uplink for good mid-flight, and the fault is on the aircraft side (medium-high)
- 10:37 (log 5) and 10:41 (log 6): the controller's own link counters (MAV, bridge port) show about 20 valid
  packets/s, then **zero valid packets for the rest of the boot**, while the same port kept receiving
  70-140 bytes/s that were not MAVLink (no checksum failures counted either). In the app flights at 17:3x:
  20 packets/s steady, 0 dropped, 0 gaps.
- A Wi-Fi or Mac-side loss leaves the serial line silent; bytes that are not packets point at the bridge
  itself (reset, hang, wrong state) or its connection: power and serial run on jumper wires (WIRING rows
  11-14). Both losses happened at high throttle with a payload (ThO 0.5-0.7) and strong vibration. Cause
  inside the bridge not determined.
- Changes the study: cause #5 (link freezes) is now split: short freezes of the TCP era (12-08/12-09, logs not
  read) remain unexplained; **total loss under load is an aircraft-side hardware/power/wiring fault**.

### F6. 10:41: motor saturation, upset, then the LAND failsafe ran full throttle on the floor (high)
- Payload flight at about 0.45 m, ThO 0.43-0.61, rear-left motor M2 at 1 835-1 855 us of a 1 950 us maximum.
  At 52.1-52.7 s M2 hit the maximum, roll went to 18 deg, then 85 deg, pitch 35 deg, vibration 45 m/s^2:
  upset and contact with the floor. The uplink died at about 52.05 s, within 0.1-0.2 s of the upset start.
- 53.03 s: radio failsafe, "Mode change to RTL failed: requires position", LAND (as designed with
  `FS_THR_ENABLE 1` and no position).
- After the clipping the EKF rejected the barometer (height test ratio 1.3-1.9) and believed it was falling at
  2-3 m/s, 4 m below the floor. **LAND therefore commanded ThO 1.0 for about 6 s with the aircraft on the
  floor**, M2 pinned at maximum ("Potential Thrust Loss (2)"), the aircraft spinning about -60 deg/s. Only at
  59.6 s did the output come down; disarm by the land detector at 65.6 s. `FS_VIBE_ENABLE 1` did not trigger.
  Chart: `dataflash/chart_onboard_1041.svg`.
- This answers the open question of what the aircraft did at 10:41. It adds a safety lesson: a controller
  failsafe is only as good as its height estimate; clipping (impacts, loose mounting) can turn LAND into
  full throttle. The ground program could not stop it because the link was dead.

### F7. Payload flights had no control margin (high)
- 10:37 and 10:41: hover ThO 0.50-0.56, rising to 0.71 as the battery sagged (11.9 → 11.3 V); the most
  loaded motor at 1 775-1 900 us; ArduPilot's AltHold guidance calls hover throttle above 0.70 dangerous.
  10:41 shows what happens when one motor reaches the limit.

### F8. The rear-left corner needs the most thrust in every flight (medium)
- Steady hover: rear motors 5-13 % above front, M2 (rear-left) highest in logs 5, 6 and 7; right-left about
  1-2 %. Either the centre of gravity sits behind (and slightly left of) the centre, or M2 (motor or propeller)
  is weaker. Both payload flights carried their load where it added to this.
- **Correction 2026-12-11 (D80):** the means above were taken by output, read as motors. Since 2026-12-07 outputs 1-4
  drive M3, M2, M4, M1. In motor order (hover.py now reads SERVOn_FUNCTION): front-back -1.3 / -1.6 %, right-left
  -1.9 / -0.7 % in logs 5 / 6, so the centre of gravity is fine; the counter-clockwise motors M1 and M2 work 4.9 / 13.5 %
  harder than M3 and M4 (a yaw imbalance, K41). M2 is still the highest motor. See `AERODECK_REAL_FLIGHT.md` R5.

### F9. What the onboard logs confirm unchanged
- Every STOP is a forced disarm (`DISARM method=MAVLink forced=1`): 5 in log 7, 1 in log 5 (at 0.7-0.8 m during a
  LAND descent at 10:37, followed by a tumble to -40/+46 deg roll).
- Normal disarm from the app while the controller still thought it was flying was refused 15 times (result 4)
  and accepted after landing was detected: correct behaviour, and the app's resend logic (D50) worked.
- No GPS fix in any log (status 1, 0 satellites). CPU load 30-36 %, no long loops of concern.
- The board does not measure its 5 V rail (POWR Vcc not available), so a bridge brown-out cannot be shown from
  the controller's side.

## 3. Changes to the study's cause ranking (section 4)

| # | Cause | Study | Now |
|---|---|---|---|
| 1 | Motor cuts in the air | high | high (onboard forced disarms) |
| 2 | Barometer errors near the floor | high exists / medium mechanism | **high**: propeller air and temperature, measured with the aircraft still (F4) |
| 5 | Link loss | high | **split**: total loss under load = aircraft-side bridge/wiring fault (F5); short freezes unexplained |
| 6 | Stabilize mid-stick | medium-high | **high**, size corrected to about +14 % (F3) |
| 10 | Heading | low | **high**: compass interference about 100 % of the Earth field (F1) |
| new | GPS/compass module dead since D60 | — | **high** (F2) |
| new | Payload flights without control margin | — | **high** (F7) |
| new | Centre of gravity / M2 weaker | — | medium (F8) |
| new | LAND failsafe with a broken height estimate | — | high, single event (F6) |

## 4. Consequences for the plan (to review together with the study)

1. **Before any flight**: inspect and fix the GPS/compass module and its cable (F2); inspect the bridge's
   power and serial jumper wires and secure them (F5); inspect M2 and its propeller and check the centre of
   gravity by hanging the aircraft from its centre (F8). These are inspections and fixing with what is on
   the aircraft; whether soldering or a printed mast counts as "new equipment" is Belal's decision.
2. **Indoors, the compass should not steer the heading** (F1). Options, each SITL first and then with Belal's yes:
   A) `COMPASS_USE 0` with `EK3_SRC1_YAW 0` (heading from the gyro only: slow drift instead of jumps, size to be
   measured in SITL and on the bench); B) move the module away from the power wires (printed mast) and re-measure; C) throttle-based
   compensation (`COMPASS_MOTCT 1`, values from F1): partial at best, because the interference exceeds the
   Earth field. Outdoors GPS flight (Stage 9) needs B plus an outdoor calibration.
3. **Stabilize stays out of AeroDeck's indoor flying** (F3): the decision is no longer about the right hover
   value; a fixed stick cannot hold height indoors.
4. **No payload flights** until hover ThO stays below about 0.45 with every motor under about 1 800 us (F7).
5. Stage 2 (controller protection) adds: understand why the vibration failsafe did not trigger at 10:41 and
   whether an EKF height check can stop LAND from driving full throttle on the ground (SITL replay of F6).
   Nothing is changed without Belal's yes.
6. Stage 5 hover setting: `MOT_THST_HOVER` about 0.30 (measured here), not 0.26 as the study proposed.
7. The STOP decision (study section 9, question 2) gains two data points: 10:37 shows STOP at 0.8 m making the
   aircraft tumble; 10:41 shows a case where cutting the motors would have been right, but no command could
   reach the aircraft.

## 5. Not covered

- Logs 1-4 (9.0 MB, older flights in ALT_HOLD without payload): normal-weight hover balance, yaw drift and the
  short link freezes of the TCP era stay as in the study. Reading them takes about 35-60 minutes.
- No full live parameter snapshot was taken; the parameters at each boot come from the logs (identical to the
  12-08 snapshot except trims, gyro offsets, `MOT_THST_HOVER` 0.3534 and counters).
- The cause inside the bridge (F5) and the true hover throttle without damage need bench and flight tests.

## 6. Corrections (2026-12-10, Stage 2 review; the text above is left as written)

- **F6, "the EKF rejected the barometer (height test ratio 1.3-1.9)": wrong.** Re-read per EKF core (XKF4, core 0,
  the only one: `EK3_IMU_MASK 1`): the height test ratio stayed at or below 0.36 from 50 to 62 s, so the barometer was
  fused throughout. What happened instead: at the impact (52.5-53.0 s, vertical acceleration -1.4 to -2.3 m/s^2,
  clipping) the inertial height ran away to -4.1 m while the barometer read -0.4 to 0.0 m; with
  `EK3_ALT_M_NSE 2.0` the filter pulled it back only at about 0.5 m/s (-4.1 m at 55.5 s, -1.7 m at 60.5 s). LAND's
  target kept descending at 0.5 m/s but stayed above the estimate, so the height controller asked for full
  throttle (ThO 1.0) from 53.2 to 58.0 s.
- **F6, "the aircraft on the floor at full throttle": refined.** Motor outputs in that window were M1 1 150-1 430,
  M2 1 949 (limit), M3 1 590-1 950, M4 1 480-1 910 us (by output 1-4; in motor order, D80: M3 1 150-1 430,
  M2 1 949, M4 1 590-1 950, M1 1 480-1 910), vertical acceleration about -9.8 m/s^2 (not moving
  vertically), attitude within 1-8 deg of level except 53.5-54.0 s (about 30 deg). The aircraft stayed down because
  the mixer was saturated by the yaw correction (it was spinning) and the payload: the demand was full throttle, the
  thrust was not. Without the payload the same estimate error could have launched it.
- **Why no controller protection acted (firmware 4.7.3 source):** the crash check needs a lean over 15 deg and an
  attitude error over 30 deg for 2 s (`crash_check.cpp`): the aircraft was nearly level. The vibration failsafe
  (`FS_VIBE_ENABLE 1`) only switches the height controller to vibration-resistant gains, it never stops the motors,
  and its innovation test uses vertical velocity innovations that do not exist without GPS (XKF3.IVD stayed 0);
  its other trigger, the EKF's own vibration flag, was not raised either (no "Vibration compensation ON" in the log).
