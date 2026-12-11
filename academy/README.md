# AeroDeck Academy

A learning path built from this project's own work: real measurements, real mistakes, nothing invented.

| # | Lesson | Draws on |
|---|---|---|
| 1 | [What keeps a quadcopter in the air, and why it drifts](01_why_it_drifts.md) | the stability study, SITL measurements |
| 2 | [MAVLink in one evening: frames, messages, the outbound gate](02_mavlink_in_one_evening.md) | `core/Sources/AeroDeckCore/MAVLink/` |
| 3 | [ArduCopter modes and failsafes: Stabilize, AltHold, LAND, the fence](03_modes_and_failsafes.md) | decisions D57-D65 |
| 4 | [Heights indoors: barometer, propeller wash and the EKF](04_heights_indoors.md) | the B32 review, K43 |
| 5 | Designing automatic cuts: why a tilt or a low reading is no proof of the floor | D83-D89, the recordings |
| 6 | Testing flight code without flying: models, recordings, SITL | AeroDeck Lab |
| 7 | Anatomy of an incident: the first hover and the propeller strike | the B32 report |

Each lesson ends with "Try it" (commands that run on your computer, with no aircraft) and its sources. Lessons 5 to 7
are open for contributors: one lesson per pull request, every number with its source
([docs/FIRST_CONTRIBUTION.md](../docs/FIRST_CONTRIBUTION.md)).
