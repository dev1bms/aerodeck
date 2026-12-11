# Lesson 2: MAVLink in one evening: frames, messages, the outbound gate

*Draws on: `core/Sources/AeroDeckCore/MAVLink/` ([Frame.swift](../core/Sources/AeroDeckCore/MAVLink/Frame.swift),
[Outbound.swift](../core/Sources/AeroDeckCore/MAVLink/Outbound.swift)), the whitelist and vector tests,
[the architecture](../docs/ARCHITECTURE.md), decision D65.*

## The road the bytes take

The app talks over Wi-Fi (TCP 5760 or UDP 14550) to an ESP32-S3 running DroneBridge, which passes the bytes over a
serial line at 57600 baud to the flight controller (ArduCopter 4.7.3). The bridge interprets nothing: both ends speak
MAVLink 2, a binary protocol of small frames, each with its own checksum.

## One frame, byte by byte

A heartbeat from the app, as stored in the test vectors
([vectors.json](../core/Tests/AeroDeckCoreTests/Vectors/vectors.json)):

```
fd 09 00 00 07 fe be 00 00 00  00 00 00 00 06 08 00 04 03  54 b2
```

| Bytes | Here | Meaning |
|---|---|---|
| 0 | `fd` | start of a MAVLink 2 frame (`MAVLinkFrame.magic`) |
| 1 | `09` | payload length: 9 bytes |
| 2-3 | `00 00` | flags; bit 0 of byte 2 marks a signed frame, 13 bytes longer |
| 4 | `07` | sequence: each sender numbers its frames 0...255; a gap means lost frames |
| 5-6 | `fe be` | sender: system 254, component 190 |
| 7-9 | `00 00 00` | message id, 24 bits, low byte first: 0 is HEARTBEAT |
| 10-18 | `00 ... 03` | payload: mode 0, type 6 (ground station), autopilot 8 (none), base mode 0, status 4 (active), version 3 |
| last 2 | `54 b2` | checksum, low byte first |

A frame is 12 bytes plus the payload (plus 13 when signed). That is how the parser knows where the next frame starts,
and how it recovers after noise: it skips bytes until the next `fd`.

## The checksum and its hidden byte

The checksum is X.25 (CRC-16/MCRF4XX), started at 0xFFFF, over every byte after `fd` to the end of the payload, then
over one byte that never travels: CRC_EXTRA. Each message has its own (HEARTBEAT 50, ATTITUDE 39, COMMAND_LONG 152),
derived from its field list, so two programs that disagree about a layout reject each other's frames instead of
reading garbage. The vectors pin the arithmetic: the checksum of the text `123456789` must be 28561. A frame whose
message has no known CRC_EXTRA cannot be checked, and the decoder never reads its fields.

## Messages are fixed layouts

A payload is fields at fixed offsets, little-endian, sorted by size. ATTITUDE (30) is the time in milliseconds at
offset 0, then roll, pitch and yaw as 32-bit floats in radians at 4, 8 and 12. A sender may cut trailing zero bytes,
so the reader pads them back: in the tests a full ATTITUDE frame of 40 bytes and its trimmed form of 14 bytes decode
alike. Three fields do much of the cockpit's work:

- HEARTBEAT `custom_mode`: ArduCopter's flight mode (0 Stabilize, 2 AltHold, 9 Land).
- HEARTBEAT `base_mode` bit 0x80: armed.
- GLOBAL_POSITION_INT `relative_alt`: millimetres above where the controller started (indoors: the raw barometer,
  lesson 4).

The controller sends little unless asked. The app asks with COMMAND_LONG 511 ("set message interval"), for example
ATTITUDE every 50 000 µs; its slower extra readings together take about 0.6 kB/s of a 5.7 kB/s serial link.

## The outbound gate: one way out

Reading is harmless; sending is not. The sockets accept only `ApprovedBytes`, which can only be made inside
[Outbound.swift](../core/Sources/AeroDeckCore/MAVLink/Outbound.swift). The gate checks bytes, not intentions: one
whole unsigned frame, a listed message, the app's own station, a correct checksum, then the message's content.

| Permission | Needs | May send |
|---|---|---|
| Reading | nothing | the fixed heartbeat, listed message rates, requests for AUTOPILOT_VERSION only, parameter and log reads |
| Flying | a `FlightPermit` the pilot turns on in this run (never stored); an arm also needs the bridge's answer, at most 6 s old, that no other program is connected | mode 0, 2 or 9; arm; disarm; RC override of channels 1-4 (roll and pitch 1240-1760, throttle and yaw 1000-2000) |
| Safety settings | a `SafetyWritePermit` for exactly the confirmed values, open 60 s, controller disarmed (D65) | PARAM_SET of nine names: link-loss action and altitude fence (lesson 3) |

Questions go out as system 254, flight frames as 255, because ArduPilot takes RC overrides only from its ground-station
id (`MAV_GCS_SYSID`, 255 on this aircraft). A program that only watches must never use 255: its heartbeat would keep
the ground-station failsafe quiet after the program that flies has died.

The tests prove the lists by brute force: every message number from 0 to 65535 with a heartbeat payload, and only 0
passes; with a COMMAND_LONG payload, only 76; every command number, only 511. Arm (400), mode change (176), motor test
(209), reboot (246), RC override (70) and parameter write (23) are refused by name, and so is an arm command hidden
behind an allowed heartbeat. The frames are also held byte for byte to the Python tools that flew the aircraft
([make_vectors.py](../lab/recordings/make_vectors.py)).

## Try it

1. Build Core and start the fake aircraft (this computer only); it records every byte it receives:
   ```bash
   cd core && swift build && mkdir -p ../lab/out
   .build/debug/aerodeck fake --scenario bench --capture ../lab/out/capture.bin --seconds 60
   ```
2. In a second terminal, also in `core/`, run the app's own session against it for 15 s. Then open
   `../lab/out/outbound-*.log` (one line per write, in hex) and read a `mav` line starting `fd09` with the table above.
   ```bash
   .build/debug/aerodeck watch --mav-port 15760 --http-port 18080 --seconds 15 --log-dir ../lab/out --report
   ```
3. When the fake has stopped, check both records against the whitelist (exit code 1 if anything else was sent):
   ```bash
   .build/debug/aerodeck verify-log ../lab/out/outbound-*.log
   .build/debug/aerodeck verify-capture ../lab/out/capture.bin
   swift test --filter OutboundWhitelist
   ```

## Sources

- `core/Sources/AeroDeckCore/MAVLink/Frame.swift`, `Messages.swift`, `MoreMessages.swift`, `Outbound.swift`;
  `core/Sources/AeroDeckCore/Link/LinkStats.swift`
- `core/Tests/AeroDeckCoreTests/WhitelistTests.swift`, `VectorTests.swift`, `Vectors/vectors.json`;
  `lab/recordings/make_vectors.py`
- `core/Sources/aerodeck/main.swift` (`fake`, `watch`, `verify-log`, `verify-capture`)
- [docs/ARCHITECTURE.md](../docs/ARCHITECTURE.md), [docs/SAFETY_DESIGN.md](../docs/SAFETY_DESIGN.md), decision D65 in
  [docs/engineering/DECISIONS.md](../docs/engineering/DECISIONS.md)
