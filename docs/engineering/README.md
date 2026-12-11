# Engineering record

These documents were written while AeroDeck was developed for its first aircraft, Q450-P1, in a private folder,
before this repository existed (5 to 11 December 2026). They are kept as they were, with only private details
replaced (home-network addresses, device identifiers, the signing team, links to files that are not published).
Read them as a lab notebook: numbers are measured, decisions are dated, nothing is rewritten afterwards.

| Document | What it records |
|---|---|
| [DECISIONS.md](DECISIONS.md) | every decision (B = bench and flight findings, D = design decisions), append only |
| [BACKLOG.md](BACKLOG.md) | the open and done work items (K-numbers) as of 11 December 2026 |
| [APP_PLAN.md](APP_PLAN.md) | how the ground station was planned and built, stage by stage |
| [APP_README.md](APP_README.md) | the app's developer notes, build and install commands, version history |
| [AERODECK_DIRECT_CONTROL.md](AERODECK_DIRECT_CONTROL.md) | direct control from the app and its safety rules |
| [AERODECK_REAL_FLIGHT.md](AERODECK_REAL_FLIGHT.md) | the first real hover, the review, and the closing list of open problems |
| [AERODECK_STABILITY_STUDY.md](AERODECK_STABILITY_STUDY.md) | why the aircraft drifts and what can and cannot be done without sensors |
| [AERODECK_STAGE2_SITL.md](AERODECK_STAGE2_SITL.md), [AERODECK_DATAFLASH_FINDINGS.md](AERODECK_DATAFLASH_FINDINGS.md) | simulator studies and on-board log findings |
| [GROUND_TOOLS_README.md](GROUND_TOOLS_README.md) | the keyboard reference pilot and the ground tools |

## Old paths in these documents

| Written as | Now |
|---|---|
| `app/Q450Core/` | `core/` |
| `app/Q450Cockpit/`, `app/project.yml`, `app/Brand/` | `cockpit/` |
| `app/tools/sitl_run.sh`, `firmware/tools/sitl_stage2.py` | `lab/sitl/` |
| `app/tools/make_vectors.py`, `app/tools/make_flight_vectors.py` | `lab/recordings/` |
| `ground/fly_keys.py` | `lab/reference-pilot/fly_keys.py` |
| module `Q450Core`, `Q450Fake`, tests `Q450CoreTests`, command `q450-tool` (renamed 2026-12-11) | `AeroDeckCore`, `AeroDeckFake`, `AeroDeckCoreTests`, `aerodeck` (`swift run aerodeck ...`) |
| `firmware/tools/mav_params.py`, `ground/find_drone.py` | `bridge/tools/` |
| `firmware/tools/df_read.py`, `mav_logs.py`, `app/tools/height_sources.py`, `smooth_summary.py` | `analytics/` |
| `firmware/tools/mav_probe.py`, `mav_attitude.py`, `ground/height_compare.py` | `doctor/` |
| `firmware/tools/mav_level.py`, `mav_compass_cal.py`, `mav_motor_test.py`, `stm32_uart_flash.py` | `builder/tools/` |
| `cad/`, `electronics/`, `stl/`, `step/`, `params/` | `hardware/q450-p1/` |
| `docs/BUILD_PLAN.md`, `ASSEMBLY.md`, `WIRING.md`, `BENCH_TEST_PROPS_OFF.md` | `builder/` |
| `firmware/README.md` | `bridge/FIRMWARE_NOTES.md` |
| `docs/audit/...`, `logs/...`, briefs, photos | not published (the private lab notebook) |
