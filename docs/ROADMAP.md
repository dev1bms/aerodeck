# Roadmap

Phases of the AeroDeck Open Source Ecosystem. Dates are not promised; real flight is outside every phase until the
reference aircraft has been repaired and inspected.

| Phase | Content |
|---|---|
| **E0, done** | the repository with one folder per component, CI, privacy scan, governance, safety and contribution guides; the website; the Developer Preview defined |
| **E1, done 2026-12-11** | licences chosen (Apache-2.0, CERN-OHL-P-2.0, CC BY 4.0), copyright holder named (Belal Alswerki); the Swift package renamed from `Q450Core` to `AeroDeckCore` and the tool to `aerodeck`; an audit of the full history (`tools/privacy_scan.py --history`, also in CI); a clean-clone check; **public repository**, tag `v0.5.0-preview.1` |
| **E2, next** | AeroDeck Doctor as one read-only report; AeroDeck Analytics as one command; the first Academy lessons; contributor onboarding; MAVLink 2 signing study |
| **E3** | beyond the Q450: controller and airframe described as data (other quadcopters, then other frames), Builder for them, a position sensor (optical flow) as an option |

The detailed work list is [engineering/BACKLOG.md](engineering/BACKLOG.md) (K-numbers) and the GitHub issues.
