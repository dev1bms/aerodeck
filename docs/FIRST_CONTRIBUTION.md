# Your first contribution

A walk from "I would like to help" to a merged pull request. No aircraft is needed: everything here runs on a
computer, against the fake aircraft or ArduPilot's simulator.

## 1. Pick something small

Issues labelled [good first issue](https://github.com/dev1bms/aerodeck/labels/good%20first%20issue) are chosen to be
done in an evening or two, each with the files to read and what "done" means. Comment on the issue before you start,
so two people do not do the same work. The labels say where the work is:

| Label | Kind of work | You need |
|---|---|---|
| `docs` | fixing and clarifying documentation and the texts the tools print | any computer, Python 3.10+ |
| `academy` | a lesson built from the project's own measurements ([academy/](../academy/README.md)) | any computer; a Mac for some "Try it" steps |
| `doctor` | a check in AeroDeck Doctor ([doctor/](../doctor/README.md)) | a Mac with Xcode 16+ (Swift 6) |
| `analytics` | log analysis in `aerodeck analyze` or the Python scripts ([analytics/](../analytics/README.md)) | a Mac for Swift, any computer for Python |

Not a first contribution: anything in the flight loop, the flight monitor or the outbound gate
(`core/Sources/AeroDeckCore/Flight/`, `MAVLink/Outbound.swift`). Those change only after a discussion in an issue
([GOVERNANCE.md](../GOVERNANCE.md)).

## 2. Set up

```bash
git clone https://github.com/<you>/aerodeck.git      # your fork
cd aerodeck
tools/check_all.sh --quick     # privacy scan, Python, recordings, website: works on any computer
cd core && swift test          # on a Mac: AeroDeck Core, about a minute
```

[GETTING_STARTED.md](GETTING_STARTED.md) has the rest: the app, the fake aircraft, the simulator.

## 3. Make the change

- One issue per pull request, on a branch of your fork.
- Code, comments and docs in English, in the style of the files around them.
- A number needs its source: a file and line in this repository, a test, or a measurement you describe. Nothing
  invented, nothing "about right".
- Never commit addresses of your network, device identifiers, positions, flight logs or personal data. The privacy
  scan catches the common cases; the rest is on you.
- If a test fails before your change, say so in the issue rather than working around it.

## 4. Check and open the pull request

```bash
tools/check_all.sh             # everything CI runs (on a Mac); --quick without Swift and Xcode
```

Then open the pull request with the template: what changed, how you checked it, and whether it touches safety. CI
runs the same checks on GitHub; a maintainer reviews. Expect questions: they are part of the review, not a verdict.

## Writing a lesson

Lessons 5 to 7 are open ([academy/README.md](../academy/README.md)); lessons 2 to 4 show the shape:

- a title, then *Draws on* with the decisions, studies and source files it uses;
- short sections, tables for measurements, about 6-7 KB of text;
- **Try it**: commands that run with no aircraft (the fake aircraft, SITL, the recordings in
  `core/Tests/AeroDeckCoreTests/Vectors/`), each one tried by you;
- **Sources**: every file the lesson draws on.

In the pull request, list each number in the lesson with the file and line it comes from. If two sources disagree,
leave the number out and say so: lessons teach what the project measured, nothing else.

## Questions

Open an issue with the **Question** template. For security problems, follow [SECURITY.md](../SECURITY.md) instead.
