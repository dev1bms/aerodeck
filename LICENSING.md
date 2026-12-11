# Licensing

AeroDeck uses three licences, one for each kind of work (chosen by the Lead Maintainer on 2026-12-11):

| Work | Licence | Full text |
|---|---|---|
| Software: apps, Core, tools, scripts, tests, recordings, website code, CI | Apache License 2.0 (`Apache-2.0`) | [LICENSE](LICENSE) |
| Hardware design: everything under `hardware/` | CERN Open Hardware Licence v2, Permissive (`CERN-OHL-P-2.0`) | [hardware/LICENSE](hardware/LICENSE) |
| Documentation: Markdown documents and their images, Academy lessons, the website's text | Creative Commons Attribution 4.0 International (`CC-BY-4.0`) | [LICENSES/CC-BY-4.0.txt](LICENSES/CC-BY-4.0.txt) |

All three are permissive: you may use, change and share AeroDeck, also in commercial and closed products, as long
as you keep the notices and say what you changed. Apache-2.0 also grants a patent licence and ends it for anyone
who sues over patents in the work.

## Which licence applies to a file

The first rule that matches wins:

1. Third-party material keeps its own licence (tables below).
2. Anything under `hardware/` is under CERN-OHL-P-2.0: CAD scripts and parameters, generated STEP, STL and 3MF
   files, the wiring diagram, ArduCopter parameter files and the hardware documents.
3. Markdown documents (`*.md`) elsewhere, the images they show, and the Academy lessons are under CC BY 4.0. The
   licence texts themselves (`LICENSE`, `LICENSES/`, `hardware/LICENSE`) are not.
4. Everything else is under Apache-2.0: source code, scripts, tests, flight recordings, configuration, brand files
   and the website's code.

The full texts of all three are also in [LICENSES/](LICENSES/), named by their SPDX identifiers.

## Copyright and attribution

Copyright 2026 Belal Alswerki, Founder and Lead Maintainer, for the work in this repository (chosen on
2026-12-11; the line is in `NOTICE`). Contributors keep the copyright of their own contributions.

To credit AeroDeck under CC BY 4.0, name "AeroDeck" and "Belal Alswerki", link https://aerodeck.devbms.com/, name the licence and say
whether you changed the text. Under Apache-2.0, keep `LICENSE` and `NOTICE` with what you redistribute.

## Name and logo

The licences grant no trademark rights (Apache-2.0 section 6, CC BY 4.0 section 2(b)(2)). Using the AeroDeck name or
logo for another product needs the Lead Maintainer's permission.

## Contributions

What you contribute is licensed under the licence of the files you change, as the licences say (Apache-2.0
section 5 for software; the same terms apply to hardware and documentation). Do not submit work you cannot
license this way.

## Third-party material in this repository

| Item | Where | Licence |
|---|---|---|
| IBM Plex Sans (Medium, SemiBold) | `cockpit/Brand/fonts/` | SIL Open Font License 1.1, `cockpit/Brand/fonts/IBM-Plex-LICENSE.txt` |
| MAVLink message ids, field layouts and CRC extras | `core/Sources/AeroDeckCore/MAVLink/`, `bridge/tools/mav_params.py` | own code written by hand from the MAVLink message definitions, which the MAVLink project publishes under the MIT licence (MAVLink guide, read 2026-12-11; the generator itself is (L)GPL-3.0 and is not used); no MAVLink source or generated code is included; credited in `NOTICE` |

## Not in this repository (fetched from upstream)

| Item | Licence | Where to get it |
|---|---|---|
| ArduPilot / ArduCopter 4.7.3 firmware and SITL | GPL-3.0 | https://github.com/ArduPilot/ardupilot (tag `Copter-4.7.3`) |
| DroneBridge for ESP32 v2.4.1 | Apache-2.0 | https://github.com/DroneBridge/ESP32 |
| QGroundControl | Apache-2.0 / GPL-3.0 | https://qgroundcontrol.com |
| CadQuery, trimesh, numpy (hardware scripts) | Apache-2.0 / MIT / BSD-3-Clause | PyPI |
| Datasheets of the parts | their vendors' copyright | linked from `builder/BUILD_PLAN.md` |
