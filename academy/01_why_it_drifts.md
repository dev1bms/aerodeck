# Lesson 1: What keeps a quadcopter in the air, and why it drifts

*Draws on: [the stability study](../docs/engineering/AERODECK_STABILITY_STUDY.md), decision D88, ArduCopter SITL runs of
11 December 2026.*

## Four propellers, three jobs

A quadcopter has no wings and no rudder. Everything it does comes from changing the speed of four propellers:

- **Up and down:** all four faster or slower together. Hovering means their thrust equals the weight; on the
  reference airframe that was 22-28 % of full power with a full battery.
- **Leaning (roll and pitch):** the propellers on one side faster than the other. The aircraft tilts.
- **Turning (yaw):** the two propellers that spin one way faster than the two that spin the other way. The
  reaction torque turns the frame.

## Leaning is how it moves sideways

Thrust always points along the frame's axis. When the frame leans by an angle θ, part of the thrust points
sideways, and the aircraft accelerates horizontally by about **g · tan θ**:

| Lean | Sideways acceleration | Speed after 1 s |
|---|---|---|
| 2° | 0.34 m/s² | 0.34 m/s |
| 4° | 0.69 m/s² | 0.69 m/s |
| 10° | 1.73 m/s² | 1.73 m/s |

## Why it keeps going after the lean ends

When the stick comes back to the centre the frame levels again, and the sideways *acceleration* stops. The
*speed* does not: nothing pushes back except air drag, which is weak at walking speed. In ArduCopter's simulator,
a 1 s lean followed by centred sticks carried the quad about **1.9 m** before it stopped (D88).

A human pilot brakes by leaning the other way. ArduCopter does it for you in its position modes (Loiter, PosHold),
but only when it knows where the aircraft is.

## Knowing where it is needs a sensor

The flight controller measures tilt and rotation very well (gyroscope, accelerometer) and height roughly (barometer).
It cannot measure horizontal position or speed with those alone: integrating the accelerometer drifts within
seconds. A position source is needed:

| Where | Sensor |
|---|---|
| Outdoors | GPS: typically 1-2 m wander in Loiter |
| Indoors | optical flow with a rangefinder, beacons, or visual odometry |

The reference aircraft has none of these indoors, so **no mode can hold its position** and AeroDeck never offers
one. What can be reduced: level-calibration error, motor and propeller imbalance, and how much speed each tap of the
stick builds (the gentler indoor lean of decision D84).

## Try it

1. Build SITL ([lab/sitl/README.md](../lab/sitl/README.md)), start `lab/sitl/sitl_run.sh nogps`, then run
   `core/.build/debug/q450-tool sitl --upstream 5760 --out lab/out/smooth --only smooth` (about 10 minutes).
2. Summarise with `python3 analytics/smooth_summary.py lab/out/smooth/smooth.csv`: compare how far each option drifts after a
   1 s lean, and how much of that is the simulator's own slow push with centred sticks.
