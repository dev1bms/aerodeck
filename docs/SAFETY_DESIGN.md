# Safety design

The aircraft protects itself; AeroDeck adds aids on top and never removes a protection. This page lists every
automatic action of the ground side, as of version 0.5.0, unchanged since 0.4.3 (decisions D83-D89 in
[engineering/DECISIONS.md](engineering/DECISIONS.md)).

## Layers

| Layer | Lives in | Acts when |
|---|---|---|
| Flight controller failsafes | ArduCopter parameters of the airframe (`hardware/q450-p1/params/`) | link lost → LAND; fence (height) → LAND; battery low → LAND; arming checks |
| Outbound gate | `core/Sources/AeroDeckCore/MAVLink/Outbound.swift` | always: only approved bytes leave the app |
| Pre-flight gate | Core `Flight/` | before arming: link quality, rest check, controller state, no second ground program |
| Flight monitor and loop | Core `Flight/FlightMonitor.swift`, `FlightLoop.swift`; the same rules in `lab/reference-pilot/fly_keys.py` | during flight: cuts and landings below |
| The pilot | STOP button / key | at any time: forced disarm at any height |

If the phone, the app or the Wi-Fi fails, only the first layer remains. That is by design.

## Automatic motor cuts (D89)

A cut that assumes the aircraft is on the floor needs more than a low height reading or a tilt: a descent or fall
(climb rate under -0.3 m/s within the last 2 s) that has just stopped (back within ±0.15 m/s), together with an impact
(vibration over the touchdown level, new clipping, a fall faster than 1 m/s) or a landing under way.

| Cut | When it acts | Signs needed besides the height |
|---|---|---|
| STOP | the pilot | - |
| Tilt, in the air | over 35° (lost control; the app asks at most 4° indoors) | none: it makes no claim about the floor |
| Tilt, on the floor | over 20° before take-off, or after a descent that has just stopped with an impact or a landing | movement stopped + impact or landing |
| No lift (take-off) | motors over 50 %, height under 0.3 m, no lift seen, no vertical movement for 0.5 s | not moving while pushing |
| No lift after a hit | as above, once a hit or fall, a descent that stopped and a low height come together | impact + movement stopped |
| Touchdown | vibration over 20 after 0.7 s of landing, the descent stopped, height under 0.5 m or 4 s of landing | impact + movement stopped |
| Below the floor (direct control) | estimate 0.7 m under the floor, barometer under 0.5 m, motors at 55 % or more, 0.7 s without vertical movement | not moving while pushing |

The tilt note names the angle that tripped it and the limit, e.g. `STOP: tilt 47 deg (limit 35)`.

## Landings instead of cuts

Lost link, battery, time limit, the controller's own LAND, height data lost, over the ceiling, motor output over the
limit for 1 s, vibration over 60 for 1 s, sensor or estimator faults: the aircraft lands under the controller's
LAND mode rather than dropping.

## Evidence

- 67 recordings of the reference pilot, replayed byte for byte by the Swift loop (Core tests).
- ArduCopter SITL scenarios: `aerodeck sitl --only direct,ceiling,fall` passed 39 of 39 checks on 11 Dec 2026
  (upright fall cut 1.48 s after reaching the floor; one motor stopped at 1.07 m: tilt cut 0.26 s after the failure).

## Known limits

- The in-air tilt cut at 35° acts at once: a collision that tips the aircraft past 35° cuts it where it is.
- When climb-rate data stops arriving, the touchdown cut cannot act; the controller's LAND disarms by itself.
- Thresholds come from one real flight, bench models and a generic simulated quad, not from many flights.
- Indoors every height is the raw barometer (propeller wash: tenths of a metre). The controller's own estimate is
  shown and logged but used by no rule until it has been checked on the ground.
