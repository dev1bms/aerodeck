# Ground station software

## QGroundControl 5.1.5 (installed 2026-12-07, with Belal's permission)

- Source: https://github.com/mavlink/qgroundcontrol/releases/tag/v5.1.5 (published 2026-10-01, stable)
- File: `qgroundcontrol-5.1.5/QGroundControl.dmg`, 269 563 218 bytes,
  SHA-256 `3af1c44ee5f5c9a3357e28293dee1b7da4da7d9ac278ad09a3fa963f737bcaa8` (matches the digest GitHub lists)
- Signature: "Notarized Developer ID", Developer ID Application: Donald Gagne (BDJKVNW2ZQ), accepted by `spctl`.
- Licence: Apache-2.0 / GPLv3 dual (project README). Personal use.
- Installed by copying the app to `/Applications`.

## Link to the drone

DroneBridge runs in Wi-Fi client mode on the home network (`dronebridge.local`). In QGroundControl:
Application Settings > Comm Links > Add: type TCP, server address `dronebridge.local`, port 5760.
UDP 14550 also works once the ground station has sent a packet to the bridge.

## Keyboard test control (decision B5, experimental)

`ground/fly_keys.py`: Stabilize + RC_CHANNELS_OVERRIDE at 20 Hz through DroneBridge. Since 2026-12-10 15:00
(Belal's request, D49) over **UDP 14550** from the Mac's fixed port 14560 (`nc -u`), TCP 5760 when nothing comes over
UDP within 3 s; `--link tcp` forces the old way, `--link udp` forbids the fallback. The link in use is printed
(`link: UDP 14550`) and written in the first note of the log. Over UDP a mode change or an arming without an answer
is sent again (at most 3 times, D50). Keys and safety stops are in its docstring. Belal runs it himself in a terminal:

```bash
.venv-tools/bin/python ground/fly_keys.py --check   # no arming
.venv-tools/bin/python ground/fly_keys.py --dry     # NO PROPELLERS, throttle limit 15 %
.venv-tools/bin/python ground/fly_keys.py           # tethered, propellers on, limit 60 %
```

Controller settings made for it on 2026-12-07 (each read back): `RC1-4_MIN 1000`, `RC1-4_MAX 2000`,
`RC_OVERRIDE_TIME 1.5`, `COMPASS_ENABLE 0`, plus the failsafes of BACKLOG K5.
Verified 2026-12-07: `--check` (overrides read back by the controller, mode Stabilize, pre-arm checks pass).
Dry run without propellers done by Belal on 2026-12-07 (his message): the stop key worked. Not reported: the other keys. **Not verified:** the automatic stops (tilt, link loss, battery) and anything with propellers.
Key `j` (2026-12-07, Belal's request): ramps the throttle to `--jump` (default 50 %, never above `--max`) in about one second. Tested only against a fake drone in the real control loop (ramp 1.0 s, largest step 2.8 %, stop key during the ramp gives 0 at once, dry-run limit kept, no effect when disarmed); **not verified with motors**. Use `--host <IP>` when the name `dronebridge.local` does not resolve.
Height and time (2026-12-08, Belal asked for a 1 m ceiling and a 1 m x 1 m box): the program now shows and logs the barometer height and the vibration level, has `--height` (no arming, 20 s readout) and lands by itself after `--max-time` seconds armed (default 60). It does **not** limit height or sideways drift (D28): a throttle ceiling in Stabilize overshot 1 m to 2.1-4.5 m in simulation and landed at 3-6 m/s, so it was removed; sideways position cannot be sensed (no fix indoors, no optical flow in this firmware build). The limit is the tether. Tested only against a fake drone (time limit lands and disarms; log columns filled); **not verified on the aircraft**. Read on the aircraft on 2026-12-08, disarmed, standing on the floor: `--check` ready (11.02 V); height from `GLOBAL_POSITION_INT.relative_alt` moves within +-0.04 m at rest (`VFR_HUD.alt` stays at 0.00 without a GPS fix, so it is not used; climb rate comes from `VFR_HUD`). **Not done:** lifting the drone by hand to see the reading follow, and any reading with the motors running.
Height hold `--hold` (2026-12-08, D29, Belal's request for a 1.2 m limit without GPS): the controller's own `ALT_HOLD` mode holds a target height from the barometer; the program asks for a climb rate (at most 0.4 m/s) from the height error, never sets a target above `--ceil` - 0.2 m (ceiling 1.2 m by default), pushes down above the ceiling, and switches to the controller's `LAND` mode 0.4 m above it, on lost height data, motor output over `--max` for 1 s, vibration over 60 for 1 s, the time limit, or when the controller lands by itself. Keys in this mode: `j` = 0.6 m, `w`/`s` = target +-0.1 m, `l` = land, space = stop. Read on the aircraft, disarmed: `PILOT_SPD_UP 2.5`, `PILOT_SPD_DN 0`, `THR_DZ 100`; modes ALT_HOLD and LAND accepted; pre-arm checks pass in ALT_HOLD; height reading followed a lift by hand to 1.22 m (Belal's terminal). One run against a crude model of ALT_HOLD (not the real controller): highest point 1.02 m with the target at its maximum, touchdown 0.5 m/s, landing on lost height data. **Never run with motors**; Belal asked for no further testing. The stick-to-climb-rate mapping is from ArduPilot's source as remembered, not measured. Barometer height is good to about +-0.3 m and the canopy is not fitted (propeller wash and light reach the sensor): the tether stays.

```bash
.venv-tools/bin/python ground/fly_keys.py --hold --host <bridge-address> --min-volt 10.9 --max-time 30
```

Flown tethered by Belal on 2026-12-08 in `--hold`, uncharged pack (logs `logs/2026-12-08_185902.csv`, `_185953.csv`, `_190240.csv`):
- `_185953`: `j`, lift-off, about 10 s between 0.3 and 0.65 m (reading), motors 35-37 %, vibration 5-8 m/s2, attitude within 5 deg. The pack sagged to 10.2-10.3 V at once; after 10 s under 10.5 V the controller's battery failsafe switched to LAND; at touchdown (vibration 35, motors 48 %, 9.85 V) the drone **tipped over** (169 deg) and the tilt stop cut the motors.
- `_190240`: two take-offs with a target of 0.1-0.2 m (`w` presses): tilt 31 deg at touchdown after `s`, then 28 deg while still on the ground at lift-off.
- Height reading: -0.2 m with the motors spooling up on the ground, one jump 0.17 -> 0.96 -> 0.22 m in 0.6 s at lift-off (uncovered barometer in the propeller wash).
Changed after that (D30), tested only against the model: the first `j` or `w` goes straight to 0.6 m; highest target = the ceiling (1.2 m), push down at +0.2 m, LAND at +0.5 m; height taken as the median of 5 readings; tilt stop at 20 deg near the ground; motors cut at touchdown while landing (vibration over `--touch-vib` 20). `firmware/tools/mav_level.py HOST [--set]` reads / sets the level trim; read-only run on the aircraft: roll -0.56, pitch +0.86 deg at rest; `--set` not run.
Level trim (2026-12-08, Belal's request, drone on a surface he checked as level): snapshot `params/2026-12-08_before_level.param` first. The trim had already been set that evening with `mav_level.py --set` from Belal's terminal: `AHRS_TRIM_X/Y` went from 0.0156528 / -0.00163896 (snapshot of 2026-12-07) to 0.00682184 / 0.0136901. Run again here: controller answered "Trim OK: roll=0.39 pitch=0.77", `AHRS_TRIM_X/Y` now 0.00697255 / 0.01353722, attitude at rest roll -0.06, pitch -0.03 deg. Not verified in flight.

Second evening session, same uncharged pack (logs `logs/2026-12-08_193421.csv`, `_194308.csv`; level trim set before `_194308`). Eight take-offs in `--hold` over the day:
- Five lifted at a motor command of 38-56 %, each with the barometer dip of -0.2 to -0.7 m that the propeller wash makes on the ground, lowest voltage 10.23-10.29 V. In `_194308` t = 60-65 s: hover at 34-35 %, reading 0.6-0.73 m, attitude within 1 deg hands-off before Belal steered left and pressed stop.
- Three did not lift (`_194308` t = 5, 30, 88 s): the controller's take-off ramp went to 94-100 %, **no barometer dip**, climb near zero (one short hop to 0.36 m, one slow rise to 0.55 m, both falling back at 100 %), voltage 9.68-9.73 V; the program's 10.0 V landing fired. Reading: the motors did not deliver thrust although commanded; the cause is not identified from this log (candidates: speed controllers cutting power on the sagging pack, propellers slipping on the collet adapters after the tip-overs; the ESC label gives no cut-off voltage). Not rejected by anything: the pack itself. Rejected: tilt or vibration (level, 5-10 m/s2).
Added after that: `--lift-max` (50 %): a take-off still under 0.3 m at that motor command is cut at once (tested against the model only).
Since 2026-12-11 (K42, D83) only before the aircraft has been seen in the air (height at or over 0.3 m for 0.5 s): after that a low
barometer reading (propeller wash, flight B32) no longer cuts the motors in the air; AeroDeck does the same.
D86 (2026-12-11, after the K42 risk tests): "seen in the air" also needs a climb of at least 0.25 m/s since arming (the
controller's VFR_HUD.climb) and the motors at or under `--lift-max` during the 0.5 s, so a barometer pushed up by
propeller air on the floor (F4: +0.52 m) is not a lift; and a hit or a fall (vibration over `--touch-vib`, new
clipping, or falling faster than 1 m/s) followed by a reading under 0.3 m within 2 s clears it, so the cut works
again on the floor after a fall. Recordings `hold_5` and `hold_6`; SITL `--only fall`.
D89 (2026-12-11, Belal: a low reading or a tilt alone is no proof of the floor): the cuts that assume the floor (20 deg
tip-over limit, touchdown, no lift after a hit) also need a descent or fall that has just stopped (climb rate back
within 0.15 m/s) with an impact or a landing under way, and the no-lift cut needs no vertical movement for 0.5 s; in
the air the tilt limit is 35 deg. The tilt note gives the angle that tripped it and the limit (K47). Recordings
`hold_7`, `hold_8`.

`height_compare.py HOST` (K51): read-only props-off comparison of the barometer, the height read today and the
controller's own estimate (needs DEV_OPTIONS 2 for the last), with true heights typed in by hand; see its header.

2026-12-09: "no heartbeat" from `fly_keys.py --host <bridge-address>`: the router had given the bridge a new address. `dronebridge.local` resolved to <bridge-address> and `--check --host <bridge-address>` passed (ready, 12.69 V: first reading on a charged pack). The address is not fixed: when the link fails, look the name up again (`dscacheutil -q host -a name dronebridge.local`) or reserve the address in the router.

First flight without the tether (B9), charged pack, `logs/2026-12-09_225040.csv`: 18 s in `--hold`. Lift-off and hover at a motor command of 22-27 % (12.2 V under load), vibration 3-5 m/s2, attitude within 1 deg hands-off. Height reading 0.37-0.89 m around the 0.6 m target, then 1.51 m after the target was raised to 1.2 m (0.3 m overshoot; "pushing down" acted); Belal pressed stop at a reading of 1.2 m. The fixes of D30 that this flight exercised: direct take-off. Not exercised: `l` landing with the touchdown cut, `--lift-max`.
Belal: sideways control responds slowly. Measured: an arrow press (4 deg) gave 1.9 deg after 0.3 s and 3.6 deg after 0.6 s; ping to the bridge 15 ms average, 88 ms worst of 40, so the command path is not the delay; the tilt was simply small. Changed: `--tilt` default 4 -> 6 deg (max 12), a tap lasts `--tap` 0.3 s, a held key keeps the tilt and ends 0.2 s after release; height loop `--gain` 1.0 -> 0.7 with a +-0.08 m band. Tested against the fake drone only.
Found on the way, not changed: telemetry from the bridge arrives in bursts about every 0.24 s (the controller sends attitude at 20 Hz; 153 of 196 messages arrived glued to the previous one; extra delay median 0.14 s, worst 0.31 s). DroneBridge setting `trans_pack_size = 576` bytes matches the burst size. It delays what this program sees (tilt stop, touchdown cut, height loop), not the commands.

Stop key (B10, 2026-12-09): only `b` (Latin or Arabic layout) cuts the motors; other keys, space included, are ignored, and whole escape sequences (shift-arrows, function keys) are swallowed so their letters cannot arm or stop. Tested against the fake drone: seven wrong keys in flight left the throttle unchanged, `b` on the Arabic layout stopped it. Not verified with motors.

Rotation keys (2026-12-09, Belal's request): `z` / `x` turn the nose left / right at `--yaw-rate` (30 deg/s, max 90) through the yaw stick (channel 4: dead zone `RC4_DZ` 20, full stick = `PILOT_Y_RATE` 202.5 deg/s, both read from the controller at start). A tap lasts `--tap`, a held key keeps turning; no yaw command is sent on the ground (with `ARMING_RUDDER 2` a yaw stick at zero throttle is the arm / disarm gesture). New log column `cmd_yaw`. Tested against the fake drone only: tap 0.32 s at 30 deg/s, held key continuous, nothing sent on the ground. **Not verified with motors**: direction (x = clockwise seen from above is the expectation) and rate.

Address found by itself and key list on the screen (2026-12-10, B14, B15, D34, D35):

```bash
.venv-tools/bin/python ground/fly_keys.py --hold     # no --host: finds the aircraft itself
.venv-tools/bin/python ground/find_drone.py --wait   # start it, then plug in the battery: it announces the address
```

Without `--host`, `fly_keys.py` asks `ground/find_drone.py`: the address that worked last time (`ground/.last_host`), the name `dronebridge.local`, then a scan of the Mac's /24 for TCP 5760 confirmed by the bridge's `/api/system/info`; it keeps trying for 60 s while the aircraft joins. `find_drone.py --wait` prints the address, rings the bell and shows a macOS notification when the aircraft appears. The key list of the chosen mode (English + Arabic, with the numbers of the run) stays on the last 10 lines of the terminal window (a scroll region; cleared on exit); `h` draws it again; `--no-pin` prints it once; a window lower than 18 lines gets the plain print. The status line is cut to the window width instead of wrapping: the voltage moved in front of the vibration, and the note at the end is always kept. Measured on the real aircraft on 2026-12-10, disarmed: found by name in 0.2 s, by last address in 0.2 s, by scan in 8.3 s; 3 heartbeats in 3 s through the found address; `fly_keys.py --height` started without `--host`. The screen was checked by replaying the program's output in a terminal emulator (pyte 0.8.2: 80x24, 60x24, 80x15, a resize) with the fake drone; the fake-drone flights (hold, yaw, arrows) behave as before. **Not verified:** how Terminal.app draws the pinned list and the Arabic column (seen only in the emulator), and the keys with motors. If a window is closed by force while the list is pinned, `reset` restores it.

Payload test `--hold --payload` (2026-12-10, B18, D36, Belal's decision): the two stops that act on motor power are off: the cut of a take-off still under 0.3 m at `--lift-max`, and the landing when the motor output stays over `--max` for 1 s. A load that is too heavy then keeps the motors at full power until `l` or `b`. From 70 % the status line warns ("MOTORS n %: little reserve left"). Everything else stays: tilt, lost link, battery, lost height data, ceiling, vibration, time limit. Reason, log `2026-12-10_102135`: the no-lift cut fired twice (51 % and 60 %, height under 0.3 m). Tested on the fake drone: with the option a take-off that never lifts went to 100 % and stopped only on `b`, a load needing 80 % in the air was not landed, the warning showed; without it both stops act as before. **Not verified with motors.** Hover without a load on 2026-12-10: 26-28 % at 11.7-12.1 V. Same logs: the link-loss stops fired three times (K15).

Lost link lands instead of cutting (2026-12-10, B19, D37, D38): nothing heard from the controller for 2 s (any message), or no heartbeat for 5 s, sets the landing state: `LAND` in `--hold`, the throttle ramp otherwise. No forced disarm. While nothing is heard the program opens a new connection every 3 s (every second inside a stop, and also while disarmed), so that `LAND` or `b` arrives as soon as the bridge answers again; a failed write never ends the program. With a dead link no key reaches the aircraft, and `q` does not quit while the screen says ARMED: Ctrl-C does.

Tested, never with the aircraft. Real `nc` processes against a local listener (`test_revive.py` in the session scratchpad): listener killed = no exception, one new attempt per second; `stop()` returns after 3.0 s; listener back = bytes arrive again after 0.7 s; an address that never answers = the loop keeps 19 passes per second, one attempt per 3 s, no `nc` left behind. Fake drone: heartbeats missing for 3 s with other data arriving = nothing happens; missing for 6 s = landing at 5 s; connection dead at 0.6 m and bridge back 4 s later = new connection and `LAND` through 1 s after that, landed, no cut in the air; never back = the program keeps trying and nothing arrives (the aircraft is then on its own: `RC_OVERRIDE_TIME 1.5`, `FS_THR_ENABLE 1`, **never checked on this aircraft**); `b` during the outage = motors off the moment the bridge is back; dead while disarmed = reconnects, then flies normally.

Logs of 2026-12-10 (six flights, named by start time). Old rule: 10:15 heartbeat gap over 2 s at 0.6 m = forced disarm; 10:18 the same at about 0.55 m although the data was back within a second; 10:36 with a load (64-67 % motor command) no data = forced disarm asked. 10:21: no height for 1 s = landing from 1.3 m. 10:31: tilt stop at 23 degrees. 10:41, new rule, with a load: data stopped at 12.9 s, landing asked, `b` pressed five times (each press blocks the loop for 3 s). In four logs (10:15, 10:31, 10:36, 10:41) no data came from the event until the program was closed, 16 to 121 s: a dead connection or the battery unplugged after the incident, the logs cannot tell. Freezes of 1.5-1.8 s while armed: 10 in the six logs.

Newest command wins (2026-12-10, D51): over UDP a mode change or an arm / disarm is sent again when no answer comes within 0.5 s (D50). An older command of the same kind that is still waiting is now dropped when a newer one is sent, so a waiting arm can never follow a stop. Before: with the answers lost, arm and then `b` 0.3 s later armed the pretend controller again 0.54 s and 1.08 s after the key. After: one arm, one forced disarm, nothing else. Pretend controller inside the test process only; not run on the aircraft.
