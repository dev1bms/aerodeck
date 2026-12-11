# Contributing to AeroDeck

Thank you for helping. AeroDeck flies real aircraft, so the bar for changes that touch flight is high and the
bar for everything else is friendly.

## Before you start

- Open an issue first for anything larger than a fix, so the approach can be agreed.
- Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [docs/SAFETY_DESIGN.md](docs/SAFETY_DESIGN.md).
- Never test with propellers on a bench, and never fly a change you have not run in the simulator
  ([lab/sitl/README.md](lab/sitl/README.md)).

## Making a change

1. Fork, branch from `main`, keep the change focused.
2. Build and test:
   ```bash
   cd core && swift test
   cd ../cockpit && xcodebuild build -project Q450Cockpit.xcodeproj -scheme Q450Cockpit -destination 'platform=macOS'
   python3 tools/privacy_scan.py
   ```
3. If you change the flight loop or the reference pilot (`lab/reference-pilot/fly_keys.py`), change **both** and
   regenerate the recordings: `python3 -B lab/recordings/make_flight_vectors.py`. The Swift loop must replay every
   recording byte for byte; explain each recording that changes in the pull request.
4. Safety-relevant changes need a decision row in `docs/engineering/DECISIONS.md` (see [GOVERNANCE.md](GOVERNANCE.md)).
5. Open a pull request using the template. CI must pass.

## Style

- Swift 6 with strict concurrency, no third-party dependencies in Core or Cockpit without an issue first.
- Python 3 standard library only for the tools; the system `nc` is the transport where sockets are refused.
- Code, comments, commit messages and docs in English. Measured numbers with how they were measured; no
  invented figures.
- Do not commit secrets, home-network addresses, device identifiers, location data or personal data. The
  privacy scan in CI blocks the common cases; you are responsible for the rest.

## Licence of contributions

What you contribute is licensed under the licence of the files you change: Apache-2.0 for software,
CERN-OHL-P-2.0 under `hardware/`, CC BY 4.0 for documentation ([LICENSING.md](LICENSING.md)). You keep the copyright
of your contribution. Submit only work you wrote or may license this way. While the repository is private,
please open issues rather than pull requests.
