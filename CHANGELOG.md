# Changelog

Versions of AeroDeck Cockpit and Core (one version for both). Dates are 2026. The full record of each change is
in `docs/engineering/APP_README.md` and `docs/engineering/DECISIONS.md` (D-numbers).

## Unreleased (E2)

- `aerodeck doctor` (AeroDeck Doctor): one read-only report on the aircraft and the link, judged with the app's
  pre-flight rules plus checks of its own (firmware, motor outputs, errors, logging, battery failsafe, the bridge's
  network mode and packet size), optionally the 20 s rest check. It ends with the audit of everything it sent; exit
  code 1 on a critical item. Tested on the fake aircraft and ArduPilot SITL, not yet on the reference aircraft.
- `aerodeck analyze` (AeroDeck Analytics; `flight-report` is its old name): one command for the controller's
  DataFlash logs, the app's flight records and ground logs. A DataFlash reader in Core, checked against
  `analytics/df_read.py` on a synthetic log (`lab/recordings/make_dataflash_vector.py`).
- Academy lessons 2-4 (MAVLink and the outbound gate; modes and failsafes; heights indoors).
- `docs/studies/MAVLINK_SIGNING.md`: a study of MAVLink 2 signing; nothing implemented.
- Contributor onboarding: `docs/FIRST_CONTRIBUTION.md`, `tools/check_all.sh`, issue templates for questions and
  lessons, good first issues. 267 tests.

## 0.5.0-preview.1 (9), 11 Dec: Developer Preview

- The repository is public (tag `v0.5.0-preview.1`). Cockpit and Core are 0.5.0 (9); the flight and safety logic is
  that of 0.4.3.
- Privacy scan of the whole Git history (`tools/privacy_scan.py --history`), also in CI.
- The project becomes one repository with one folder per component (layout approved 2026-12-11), CI, a privacy scan,
  governance, safety and contribution guides, and the website https://aerodeck.devbms.com/.
- Licences: software Apache-2.0, hardware design CERN-OHL-P-2.0, documentation CC BY 4.0 (`LICENSING.md`, `NOTICE`); copyright 2026 Belal Alswerki,
  also shown in the app's About window.
- Renamed before the first public release: the Swift package `Q450Core` is now `AeroDeckCore`, `Q450Fake` is
  `AeroDeckFake` and the command `q450-tool` is `aerodeck` (`swift run aerodeck ...`). The app's bundle identifier
  and its stored data are unchanged.

## 0.4.3 (8), 11 Dec

- A low height reading or a tilt alone is no longer taken for the floor: the floor cuts also need a descent that has
  just stopped plus an impact or a landing under way; in the air the tilt limit is 35° (D89). The tilt note gives the
  angle that tripped it (K47). 245 tests; SITL `direct, ceiling, fall` 39 of 39.

## 0.4.2 (7), 11 Dec

- Lift-off is seen only with a real climb; a hit or a fall re-arms the no-lift cut (D86). The controller's own height
  estimate is shown and logged when DEV_OPTIONS is 2; no rule uses it (D87). 244 tests.

## 0.4.1 (6), 11 Dec

- The no-lift cut acts only before lift-off is seen (D83); a gentler indoor lean (D84). 237 tests.

## 0.4.0 (5), 11 Dec

- After the first real hover: ceiling by the height asked for (D79), motor outputs in motor order (D80), flight review
  and replay (D81), app ceiling and controller fence apart (D82). 233 tests.

## Before 0.4.0

- 0.1 to 0.3, 5 to 10 Dec: read-only ground station, the outbound gate, the bridge finder, telemetry, the arming gate,
  direct control, the AeroDeck brand (D70). See `docs/engineering/APP_PLAN.md`.
