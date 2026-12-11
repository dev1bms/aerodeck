# Lesson 4: Heights indoors: barometer, propeller wash and the EKF

*Draws on: [the B32 review](../docs/engineering/AERODECK_REAL_FLIGHT.md), finding F4 of
[the onboard-log findings](../docs/engineering/AERODECK_DATAFLASH_FINDINGS.md),
[the stability study](../docs/engineering/AERODECK_STABILITY_STUDY.md), decisions D82, D85, D87, D90, B32, backlog
K43.*

## What the aircraft can measure

Indoors the reference aircraft has two sources of height information: a barometer (an SPL06-001, uncovered when
these logs were taken) and the accelerometers of its one IMU. It has no rangefinder and no optical flow; its GPS
module and compass are not used indoors. Nothing on board measures the distance to the floor. A barometer measures air
pressure, and height is worked out from the change (near sea level 1 hPa is about 8.4 m), so anything that disturbs
the air near the sensor looks like a change of height.

## Propeller air moves the reading

| Seen on the aircraft | Result | Source |
|---|---|---|
| On the floor, not moving, propellers turning slowly | barometer height median +0.52 m, up to +0.87 m | F4 |
| The same minutes | sensor temperature fell from 43.9 C to 33.1 C in the propeller air | F4 |
| Spool-up before take-off | dips of -0.2 to -0.7 m (15 of 25 take-offs) | study |
| Lift-off | single jumps of +0.6 to +1.6 m (12 take-offs) | study |
| Disarmed, warm board | 7.4 m drift in 41 min at 41.9 C | study |

## Two estimates, one aircraft

ArduCopter's estimator (the EKF) blends the accelerometers (they react at once, but integrated they drift within
seconds, lesson 1) with the barometer (anchored to the air pressure, so moved by whatever moves the air). Height hold
(AltHold) flies by this estimate.

The catch (D82): indoors there is no GPS, so the controller has no EKF origin, and two things fall back to the
**raw barometer**: the height the app receives (GLOBAL_POSITION_INT `relative_alt`) and the altitude fence. The climb
rate the app receives (VFR_HUD `climb`) is the EKF's. The app's height and climb rate therefore come from different
estimates, and disagree whenever the air disturbs the sensor.

## B32: the first height-hold hover

At lift-off the app read 0.33 → -0.63 → 0.78 → 1.24 → 0.66 → 0.12 m in 0.6 s, exactly the onboard barometer
(CTUN.BAlt), while the controller's own estimate (CTUN.Alt) rose smoothly 0.29 → 0.63 m. The flight then ended badly
for another reason: after a 5.9° lean it drifted (no position sensor), the front-right propeller struck an object,
the pilot pressed STOP at 1.05 m and it fell upside down; nobody was hurt (B32, D78).

The height lesson came from the climb. The app then stopped a climb by the measured height, which reached it 0.3-0.6 m
behind the controller's target, so with a 1.2 m ceiling the target reached 1.61 m and the estimate 1.54 m. The
controller's fence limit goes by the raw barometer, which stayed under 1.2 m through the climb (apart from one 1.24 m
spike at lift-off) while the estimate passed 1.2 m by 0.34 m. The fix (D79) stops a climb by the higher of the
measured height and the height the app has *asked for*, which a sliding barometer cannot move. It remains a limit,
not a guarantee.

## Barometer against estimate, measured

K43 compared them: in SITL against the simulator's true height, and on B32's onboard log.

| | raw barometer | the app's median of 5 | EKF (VFR_HUD `alt`, DEV_OPTIONS 2) |
|---|---|---|---|
| scatter in SITL, barometer noise 0.17 m | sd 0.16-0.19 m | sd 0.05-0.12 m | sd 0.005-0.026 m |
| delay behind the true height in SITL, no noise / noise | 70 / 160 ms | 270 / 350 ms | 0 / 110 ms |
| scatter on the aircraft (B32, armed) | 0.122 m | - | 0.024 m |

The EKF is smoother and earlier, but not independent of the barometer: a barometer 0.6 m too high for 6 s moved it
within about 2 s, and the simulated aircraft sank 0.74-0.77 m to keep it. On the floor before B32's lift-off it climbed
to +0.26 m while the barometer stayed within ±0.14 m. Near the floor nothing on board can say which one was right.

## What the project decided

- The flight loop uses the median of the last five heights: single spikes do not move it, a slow error does.
- D87: when the controller sends its estimate (DEV_OPTIONS value 2), AeroDeck shows it as "Controller estimate" next
  to "Barometer alone" and logs it. No rule acts on it.
- D90: no safety rule uses the estimate until it has been checked: first DEV_OPTIONS 2 on the aircraft (K50), then a
  propellers-off ground comparison against taped heights (K51, `doctor/height_compare.py`).
- The rest check (20 s, still, disarmed) advises when barometer noise is over 0.10 m (cover it with open-cell foam)
  or drift over 0.5 m per minute (let the board warm up).
- A true height above the floor needs a rangefinder, which is not fitted. Every height AeroDeck's rules use indoors
  is the raw barometer, with tenths of a metre of error.

## Try it

1. B32's lift-off in the real record: time, the height the app received, the EKF climb rate.
   ```bash
   awk -F, 'NR == 1 || ($1 >= 12.6 && $1 <= 13.2) {print $1, $9, $10}' core/Tests/AeroDeckCoreTests/Vectors/flight_b32_app.csv
   ```
2. AeroDeck's own review of that record (`analyze`, also called `flight-report`): look for the "abnormal reading" and
   "asked height" rows in `lab/out/b32/flight_b32_app.md`.
   ```bash
   cd core && swift build && cd ..
   core/.build/debug/aerodeck analyze --out lab/out/b32 core/Tests/AeroDeckCoreTests/Vectors/flight_b32_app.csv
   ```
3. In SITL ([lab/sitl/README.md](../lab/sitl/README.md)) with barometer noise added, the three heights against the
   simulator's truth (DEV_OPTIONS 2 is set in the simulated controller only):
   ```bash
   lab/sitl/sitl_run.sh nogps                                                      # terminal 1
   K43_BARO_RND=0.3 core/.build/debug/aerodeck sitl --upstream 5760 --out lab/out/estimate --only estimate
   python3 analytics/height_sources.py lab/out/estimate
   ```

## Sources

- [docs/engineering/AERODECK_REAL_FLIGHT.md](../docs/engineering/AERODECK_REAL_FLIGHT.md) (R1, K43),
  [AERODECK_DATAFLASH_FINDINGS.md](../docs/engineering/AERODECK_DATAFLASH_FINDINGS.md) (F4),
  [AERODECK_STABILITY_STUDY.md](../docs/engineering/AERODECK_STABILITY_STUDY.md) (sections 1, 2, 6)
- [docs/engineering/DECISIONS.md](../docs/engineering/DECISIONS.md): B32, D78, D79, D82, D85, D87, D90;
  [BACKLOG.md](../docs/engineering/BACKLOG.md): K43, K50, K51
- `core/Sources/AeroDeckCore/Flight/RestCheck.swift`, `HeightLimits.swift`;
  `core/Tests/AeroDeckCoreTests/Vectors/flight_b32_app.csv`
- `analytics/height_sources.py`, `doctor/height_compare.py`, `core/Sources/aerodeck/main.swift`,
  `core/Sources/aerodeck/SITL.swift`
