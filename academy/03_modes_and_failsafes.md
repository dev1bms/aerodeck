# Lesson 3: ArduCopter modes and failsafes: Stabilize, AltHold, LAND, the fence

*Draws on: decisions D57-D65, D74, B28, K22, [the stage-2 SITL study](../docs/engineering/AERODECK_STAGE2_SITL.md),
[ControllerSafety.swift](../core/Sources/AeroDeckCore/Flight/ControllerSafety.swift).*

## Who flies when the app stops

If the phone, the app or the Wi-Fi fails, only the flight controller's own settings still act: the first safety
layer is a handful of ArduCopter parameters, not the app. The outbound gate lets AeroDeck ask for three modes only:

| Mode | Number | The throttle stick means | Height is kept by |
|---|---|---|---|
| Stabilize | 0 | motor power, directly | the pilot alone |
| AltHold | 2 | climb or sink rate; centred = stay | the controller's height estimate (lesson 4) |
| Land | 9 | the controller comes down where it is | the controller, until it disarms on the ground |

None of them holds position (lesson 1). In the simulator a failsafe LAND held its height for about 4 s, then came
down at 0.5 m/s (D57).

## Stabilize: the throttle is yours

The first flight from the app (D60) ran in Stabilize because "Height hold" was not ticked. The take-off key jumped the
throttle to 50 %, while hover is 26-28 %; the aircraft climbed at about 2 m/s into the ceiling, STOP worked, and it
fell from the ceiling. The onboard log refined the size (F3): the true hover was about 0.30 of full output and
mid-stick gave 0.353, only about 14 % too much, yet enough to reach a 2.4 m ceiling in under 2 s. **In Stabilize no
fixed stick value is safe indoors.** D61 made Stabilize a choice picked by name under a red warning, and D75 removed
it from every screen: height hold is the indoor mode.

## AltHold and the altitude fence

`FENCE_TYPE 1` limits maximum altitude only, so it works without GPS. In AltHold the controller stops the climb at
`FENCE_ALT_MAX - FENCE_MARGIN`; above `FENCE_ALT_MAX` it runs `FENCE_ACTION` (2 = land). Stabilize has no such stop.
SITL, fence 1.7 m, margin 0.5 m:

| Scenario | Result |
|---|---|
| AltHold, full climb stick for 8 s | stopped at 1.21 m and held (1.7 - 0.5 = 1.2 m) |
| Stabilize, stick just above hover, fence off | 24.5 m in 11 s |
| Stabilize, the same, fence on | LAND at 1.84 m after 2.2 s, but it kept rising to 4.26 m |

The fence is a real ceiling only in height hold, and indoors it reads the raw barometer (D82, lesson 4).

## Link loss: the radio failsafe

The aircraft has no RC receiver: the ground station's RC overrides are its radio. About 1 s after the last override
while armed, the radio failsafe fires (`RC_FS_TIMEOUT`) and does what `FS_THR_ENABLE` says: 1 = RTL (return to
launch), 3 = LAND. RTL without a position becomes LAND. The ground-station failsafe follows after `FS_GCS_TIMEOUT`
(5 s); `FS_GCS_ENABLE 5` means LAND. SITL, link cut in a hover:

| Hover | Settings | What the controller did |
|---|---|---|
| 1.3 m, no GPS | old (`FS_THR_ENABLE 1`) | LAND 0.94 s after the cut, disarmed 10.2 s after it |
| 1.3 m, GPS fix | old | **RTL: climbed from 1.31 to 3.81 m in 4 s**, LAND when the ground-station failsafe came at 5 s |
| 1.0 m, GPS fix | indoor (`FS_THR_ENABLE 3`) | LAND 0.99 s after the cut, no climb |

## D58: the GPS trap

Indoors there is normally no GPS fix, so a link loss is LAND. Near a window a fix can appear, and the same loss turns
into RTL, a climb towards `RTL_ALT_M` 15 m (D58, K22). D60 hit the ceiling at about 2.0-2.2 m of barometer height, so
a 2.5 m climb is a ceiling strike. The indoor profile (D64, D65) therefore always lands: in SITL, LAND 1.0 s after the
cut with and without GPS. Writing these values on the reference aircraft was approved (B28); its parameter file
[q450-p1_2026-12-10.param](../hardware/q450-p1/params/q450-p1_2026-12-10.param) holds them.

## A failsafe is only as good as its height estimate

In a payload flight at 10:41 a motor hit its limit, the aircraft was upset into the floor and the link died; the
failsafe went to LAND ("Mode change to RTL failed: requires position"). The impact made the inertial height run away
to -4.1 m while the barometer read -0.4 to 0.0 m. LAND's target stayed above that estimate, so it asked for full
throttle from 53.2 to 58.0 s with the aircraft on the floor (F6, corrected); only a saturated mixer kept it down. No
4.7.3 parameter stops this: in SITL a similar error during LAND climbed 10-125 m (D74, K33). The remedies are no
impacts, a firm controller mount, and STOP after any crash on the ground.

## What AeroDeck may write

The indoor profile: `FS_THR_ENABLE 3`, `FS_GCS_ENABLE 5`, `FENCE_ENABLE 1`, `FENCE_TYPE 1`, `FENCE_AUTOENABLE 0`,
`FENCE_ALT_MAX 1.7`, `FENCE_MARGIN 0.5`, `FENCE_ACTION 2`. With `RTL_ALT_M` (outdoors, RTL chosen) these nine names
are all the outbound gate lets the app write: only confirmed values, only while disarmed, each read back (lesson 2).

## Try it

SITL is a generic quadcopter: compare behaviours, do not read its numbers as a prediction for your aircraft.

1. Build SITL once ([lab/sitl/README.md](../lab/sitl/README.md)), then let AeroDeck's own code fly the fence and an
   indoor link cut. Read `lab/out/a4/verdict.txt` and `transcript.txt`.
   ```bash
   cd core && swift build && cd ..
   lab/sitl/sitl_run.sh nogps                                    # terminal 1
   core/.build/debug/aerodeck sitl --upstream 5760 --out lab/out/a4 --only indoor,fence --gps off   # terminal 2
   ```
2. D58 in a simulator the script starts itself, older values against indoor ones, both with a GPS fix. Each printed
   line lists the modes the controller went through; records go to `lab/out/sitl_stage2/`.
   ```bash
   python3 lab/sitl/sitl_stage2.py run base_gps_cut indoor_gps_cut
   ```
3. Compare with the airframe: `grep -E '^(FS_THR|FS_GCS|FENCE_)' hardware/q450-p1/params/q450-p1_2026-12-10.param`

## Sources

- [docs/engineering/DECISIONS.md](../docs/engineering/DECISIONS.md): D57, D58, D60, D61, D64, D65, D74, D75, D82, B28;
  [BACKLOG.md](../docs/engineering/BACKLOG.md): K22, K33
- [AERODECK_STAGE2_SITL.md](../docs/engineering/AERODECK_STAGE2_SITL.md) (2.1, 2.2, 2.5),
  [APP_PLAN.md](../docs/engineering/APP_PLAN.md) (9.1, 9.6),
  [AERODECK_DATAFLASH_FINDINGS.md](../docs/engineering/AERODECK_DATAFLASH_FINDINGS.md) (F3, F6, section 6)
- `core/Sources/AeroDeckCore/Flight/ControllerSafety.swift`, `FlightProfile.swift`;
  `core/Sources/AeroDeckCore/MAVLink/Outbound.swift`, `Messages.swift`
- [docs/SAFETY_DESIGN.md](../docs/SAFETY_DESIGN.md), `lab/sitl/README.md`, `lab/sitl/sitl_stage2.py`,
  `hardware/q450-p1/params/q450-p1_2026-12-10.param`
