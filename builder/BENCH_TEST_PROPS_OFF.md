# Props-off bench test (D74 step 6 + K36 dry run), prepared 2026-12-10

Goal: on the real aircraft, with the values of D76/D77, show that (1) AeroDeck can take the controls and arm (the
pre-arm "RC not found" clears), (2) STOP stops the motors at once, (3) **the controller on its own** disarms when the
link dies, without any help from the app, and (4) on Belal's iPhone, leaving the app lands and disarms (K27).
Nothing here takes off; nothing here writes a parameter. Runs only after Belal's yes for this test.

## Failsafes, named before anything spins

1. **Propellers off**: all four, checked by Belal by eye before the battery goes in (motor bells still turn at idle:
   hands, cables and loose things away from the motors).
2. **STOP** in the app: forced disarm at once.
3. **The controller's own**: link loss → disarm on the ground (FS_THR_ENABLE 3 / FS_GCS_ENABLE 5; RC overrides held
   1.5 s, radio failsafe after 1 s more); and `DISARM_DELAY 10`: armed on the ground with throttle at zero, it
   disarms by itself after 10 s.
4. **The app's dry run**: Stabilize, throttle limited to 15 %, the sticks do nothing on the ground; *Take off* is not
   pressed in any step.
5. **Last resort**: Belal unplugs the battery if the motors still turn 5 s after any stop.

## Setup

- Belal: propellers off, aircraft on the floor, battery in (12.2 V or more, arming refused under 11.4 V), AeroDeck
  **closed on his iPhone** for tests 1-3 (a running app on the bridge's list blocks taking the controls).
- This session: no reader on the bridge during the tests (a new program on the list while armed counts as an
  intruder); health read right before; drives AeroDeck 0.3.0 (4) in the iPhone simulator on the Mac, connected to the
  real aircraft (the same app and code as on the phone).
- Pilot checklist on the Fly screen, *Dry run*: ticked by this session on Belal's word (propellers off, battery,
  frame, room, pilot), and the pilot declaration accepted on his behalf as part of his yes.

## Tests

| # | Step | Expected | Measured by |
|---|---|---|---|
| 1 | Take the controls (Dry run) | controls taken; pre-arm passes ("RC not found" gone) | screen |
| 2 | Arm, watch 5 s, then **STOP** | motors at idle (about 10 %), four even motor bars, no red warning; STOP: disarmed at once | screen, Belal's eyes |
| 3 | Arm, after 2-3 s **freeze the app** (`kill -STOP`, the app cannot send anything, not even LAND) | the controller disarms by itself within about 1-3 s (SITL: 0.92 s); well before the 10 s auto-disarm | Belal's eyes and clock, then the onboard log (failsafe and disarm events with times) |
| 4 | (Belal, on his iPhone, after the simulator app is closed) Take the controls (Dry run), arm, press the Home button | the app sends LAND as it leaves the front; landed, so the controller disarms | Belal's eyes; the app's flight record |

Stop the session at once if: arming happens without the controls taken; any motor turns faster than idle; a red
warning shows; a stop does not stop the motors within 5 s (then the battery plug).

## After

- Health read; the newest onboard log downloaded (`firmware/tools/mav_logs.py`) and its arm, failsafe and disarm
  events written into this file with times; the app's flight records (Flights & logs) for tests 2-4.
- Decision recorded (D78) and K36 / D74 step 6 updated. Still before any flight: K18 bottom plate.

## Results (run 2026-12-10 23:12-23:15 on Belal's yes "نعم، ابدأ"; propellers off)

Before: health read 23:12, all sensors healthy, pre-arm checks failing (expected while no app holds the controls), battery 12.23 V.
App: AeroDeck 0.3.0 (4) in the iPhone simulator, Dry run, Indoor, connected to the real aircraft; checklist and
declaration ticked on Belal's word. Onboard log `logs/onboard/2026-12-10_bench/log_005.bin` (1,429,746 B, complete,
sha256 `5f8ac84d0b6ff16e…`), read with `df_read.py`. Log times are seconds since the controller booted; the
log and the Mac clock agree within about 0.2 s (boot ≈ 23:05:07).

| # | Result | Evidence |
|---|---|---|
| 1 | **Pass.** Controls taken (Dry run, Stabilize); pre-arm passed, arming accepted | `bench_test/t1_controls_taken.png` |
| 2 | **Pass.** Armed 531.97 s (23:13:59); motors started 2.0 s later at exactly 1100 µs on all four (idle, MOT_SPIN_ARM 0.1), never higher; STOP 539.14 s (23:14:06): disarm forced by MAVLink, motor outputs back to 1000 µs in the same 0.1 s log step | `t2_armed_idle.png`, `t2_after_stop.png`; log ARM/EV/RCOU |
| 3 | **Pass.** Armed 561.50 s; motors at 1100 µs from 563.60 s; app frozen at 23:14:33.84 (`kill -STOP`); the last RC override reached the controller at about 566.80 s (overrides dropped at 568.30 s = +1.5 s, RC_OVERRIDE_TIME); **"Radio Failsafe - Disarming" at 567.80 s, disarm method RADIOFAILSAFE, 1.0 s after the last command** (RC_FS_TIMEOUT 1; SITL 0.92 s); motor outputs 1000 µs from the next log step. GCS failsafe followed at 572.01 s (5 s after the last heartbeat), already disarmed. The 10 s auto-disarm was not reached. | `t3_armed_before_freeze.png`; log MSG/ARM/ERR/RCI2/RCOU |
| 4 | Not confirmed. The onboard log shows one more arming at about 23:28 (Stabilize, motors 16.7 s, then "landed" and a normal disarm); Belal has not said which test it was. Belal then flew with propellers from the Mac (B32, D78) | `logs/onboard/2026-12-10_flight/log_005.bin` |

Other: battery 12.15-12.23 V in the log; after the test the watcher read disarmed, Stabilize, all four outputs 1000 µs,
no vibration, 0 frames lost; "RC receiver FAIL" and pre-arm FAIL are the expected no-RC state after a radio failsafe.
Seen during the log download: AeroDeck **0.2.0 (2)** (an old debug build in `app/build/dd-a4/`) was open on the Mac;
its checklist names the app's own Maximum altitude (1.2 m there) as "controller fence", while the controller holds
1.7 m. Belal was asked to close it and use the iPhone (0.3.0 (4)) with Maximum altitude 1.7 m.
