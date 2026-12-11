# Roadmap

Phases of the AeroDeck Open Source Ecosystem. Dates are not promised; real flight is outside every phase until the
reference aircraft has been repaired and inspected.

| Phase | Content |
|---|---|
| **E0, done** | the repository with one folder per component, CI, privacy scan, governance, safety and contribution guides; the website; the Developer Preview defined |
| **E1, done 2026-12-11** | licences chosen (Apache-2.0, CERN-OHL-P-2.0, CC BY 4.0), copyright holder named (Belal Alswerki); the Swift package renamed from `Q450Core` to `AeroDeckCore` and the tool to `aerodeck`; an audit of the full history (`tools/privacy_scan.py --history`, also in CI); a clean-clone check; **public repository**, tag `v0.5.0-preview.1` |
| **E2, done 2026-12-11** | AeroDeck Doctor as one read-only report (`aerodeck doctor`, tested on the fake aircraft and ArduPilot SITL; the reference aircraft is read after its repair); AeroDeck Analytics as one command (`aerodeck analyze`, with a DataFlash reader in Core); Academy lessons 2-4; contributor onboarding ([FIRST_CONTRIBUTION.md](FIRST_CONTRIBUTION.md), `tools/check_all.sh`, good first issues); the [MAVLink 2 signing study](studies/MAVLINK_SIGNING.md), not implemented |
| **E3, next** | a Doctor screen in the app; beyond the Q450: controller and airframe described as data (other quadcopters, then other frames), Builder for them, a position sensor (optical flow) as an option |

The detailed work list is [engineering/BACKLOG.md](engineering/BACKLOG.md) (K-numbers) and the GitHub issues.
