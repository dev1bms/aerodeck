# Licensing

**No licence and no copyright holder have been chosen yet.** Until a `LICENSE` file is added here by the Lead Maintainer, all rights are
reserved and the repository is private.

The options under review (software / hardware / documentation):

| Option | Software | Hardware | Docs |
|---|---|---|---|
| 1 | Apache-2.0 | CERN-OHL-P-2.0 | CC BY 4.0 |
| 2 | GPL-3.0 | CERN-OHL-S-2.0 | CC BY-SA 4.0 |
| 3 | MIT | CERN-OHL-P-2.0 | CC BY 4.0 |

## Third-party material in this repository

| Item | Where | Licence |
|---|---|---|
| IBM Plex Sans (Medium, SemiBold) | `cockpit/Brand/fonts/` | SIL Open Font License 1.1, `cockpit/Brand/fonts/IBM-Plex-LICENSE.txt` |
| MAVLink message ids, field layouts and CRC extras | `core/Sources/Q450Core/MAVLink/`, `bridge/tools/mav_params.py` | own code written from the MAVLink message definitions (MIT licence per the 2026-12-11 audit; re-checked at the licence review before release); no generated MAVLink code is included; credit due in a NOTICE file |

## Not in this repository (fetched from upstream)

| Item | Licence | Where to get it |
|---|---|---|
| ArduPilot / ArduCopter 4.7.3 firmware and SITL | GPL-3.0 | https://github.com/ArduPilot/ardupilot (tag `Copter-4.7.3`) |
| DroneBridge for ESP32 v2.4.1 | Apache-2.0 | https://github.com/DroneBridge/ESP32 |
| QGroundControl | Apache-2.0 / GPL-3.0 | https://qgroundcontrol.com |
| CadQuery, trimesh, numpy (hardware scripts) | Apache-2.0 / MIT / BSD-3-Clause | PyPI |
| Datasheets of the parts | their vendors' copyright | linked from `builder/BUILD_PLAN.md` |
