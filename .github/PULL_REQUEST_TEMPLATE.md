## What and why

<!-- One paragraph. Link the issue. -->

## How it was checked

<!-- Commands run and their results (tests N/N, SITL scenario verdicts, screenshots for UI). -->

## Safety

- [ ] This change does not touch what the app may send, the flight loop, the cuts, parameter writes or the reference pilot
- [ ] or: it does, and it has a decision row in `docs/engineering/DECISIONS.md`, a test that fails without it, and the recordings were regenerated (each changed recording is explained above)
- [ ] No bench test was run with propellers on
- [ ] `python3 tools/privacy_scan.py` passes; no personal data, home addresses, device ids or locations added
