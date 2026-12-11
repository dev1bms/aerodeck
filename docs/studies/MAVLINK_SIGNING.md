# MAVLink 2 signing: a study for AeroDeck

*Study, 2026-12-11. Nothing here is implemented; implementation needs the maintainer's approval.*

Read: ArduPilot tag `Copter-4.7.3` (commit `d9c5097c`, the reference aircraft's firmware; paths relative to its root,
`MH` = `modules/mavlink/pymavlink/generator/C/include_v2.0/mavlink_helpers.h`), the AeroDeck sources of this date, and
the pages in section 8.

## 1. How MAVLink 2 signing works

- A signed frame sets incompat flag `0x01` and adds 13 bytes: link id (1), timestamp (6; 10 µs units since
  2015-01-01 GMT), signature (6) [S1]; `mavlink_types.h:33,308`.
- Signature = first 48 bits of SHA-256(key + header + payload + CRC + link id + timestamp) (`MH:77-102,141-147`);
  the key is 32 bytes held by both ends [S1].
- Replay protection: per stream (system id, component id, link id) timestamps must grow; a new stream is accepted only
  if at most one minute behind the receiver's own timestamp (`MH:16,175-208`). Senders add one per frame and start from
  the larger of the clock and a persisted value [S1].
- Each receiver chooses which unsigned frames it still takes (`MH:793-800`); the spec suggests USB and RADIO_STATUS [S1].
- No encryption: telemetry, parameters and logs stay readable. The key travels in clear in SETUP_SIGNING (id 256,
  `message_definitions/v1.0/common.xml:6691-6697`): secure link only, never logged [S1].

## 2. What ArduCopter 4.7.3 does

| Topic | Behaviour | Where |
|---|---|---|
| Built in | yes wherever the GCS is; the reference image holds its texts (`Won't setup signing when armed`) | `libraries/GCS_MAVLink/GCS_config.h:18-20`; image of `bridge/FIRMWARE_NOTES.md` |
| Set a key | SETUP_SIGNING only; refused while armed; saved and active at once on every channel. Mission Planner and MAVProxy (`signing setup`) use it [S2][S3] | `GCS_MAVLink/GCS_Common.cpp:4364-4365`, `GCS_MAVLink/GCS_Signing.cpp:72-103` (76-79) |
| Storage | magic + timestamp + key in the `StorageKeys` area (offset 8064, 64 B), not a parameter | `GCS_Signing.cpp:29-39`, `libraries/StorageManager/StorageManager.cpp:79` |
| Key set | every MAVLink 2 port signs its output (link id = channel) and drops unsigned or bad input: not handled, not forwarded | `GCS_Signing.cpp:135-166`, `GCS_Common.cpp:229-231,1881-1887`, `GCS_MAVLink/MAVLink_routing.cpp:119-121` |
| Unsigned accepted | all of channel 0 ("USB on ChibiOS boards"; TCP 5760 in SITL); elsewhere RADIO_STATUS and RADIO only | `GCS_Signing.cpp:111-129` |
| `MAVn_OPTIONS` bit 0 | "Accept unsigned MAVLink2 messages": the channel ignores the key; reboot needed | `GCS_MAVLink/GCS.h:538`, `GCS_MAVLink_Parameters.cpp:211-217`, `GCS_Signing.cpp:138` |
| `MAV_OPTIONS` bit 0 | system-id filter only (spoofable), not security | `GCS_MAVLink/GCS.cpp:61-66`, `GCS_Common.cpp:7178-7200` |
| Clearing | all-zero key and zero timestamp disable signing | `GCS_Signing.cpp:150-165`, `common.xml:6692` |
| Timestamp | boot: stored + 60 s; saved every 30 s and on GPS time; raised by newer valid frames | `GCS_Signing.cpp:146,172-229`, `libraries/AP_RTC/AP_RTC.cpp:101-102`, `MH:206-208` |
| Streams | 16 for all channels, kept until reboot; a 17th is refused | `GCS_Signing.cpp:42`, `mavlink_types.h:273`, `MH:175-180` |
| SITL | same code; 5760 = channel 0, 5762 = SERIAL1 | `libraries/AP_HAL_SITL/SITL_State.h:33-36` |

Reference airframe (`hardware/q450-p1/params/q450-p1_2026-12-10.param`): SERIAL0 (USB), 1 and 2 on MAVLink 2,
`MAV1..3_OPTIONS` 0, `FS_GCS_ENABLE` 5 (Land), `FS_GCS_TIMEOUT` 5 s, `MAV_GCS_SYSID` 255. The bridge is on SERIAL2
(B4), which by `GCS_Common.cpp:2845-2854` and the serial order (`libraries/AP_HAL_ChibiOS/hwdef/MatekF405-TE/hwdef.dat:81`)
is channel 2. Residual (my reading of `GCS_Signing.cpp:146,205` and `MH:182`, not tested): a frame sent in the last
30 s before power-off is newer than the stored timestamp and could be accepted once after the next boot.

## 3. What AeroDeck does today

- **Core parser** skips the 13 bytes when bit 0 is set (`core/Sources/AeroDeckCore/MAVLink/Frame.swift:148-153`) but
  neither checks nor keeps the signature (`Frame.swift:70-89`): a signed frame is used like an unsigned one, unmarked.
- **Flight-loop parser** (`core/Sources/AeroDeckCore/Flight/FlightDrone.swift:221-242`, a port of
  `bridge/tools/mav_params.py:31-50`) ignores the flag; the 13 bytes are skipped one by one, so a `0xFD` among them can
  start a false frame. `doctor/mav_probe.py:37-39` and `lab/sitl/sitl_stage2.py:126-135` handle the flag.
- **Outbound**: unsigned only (`Frame.swift:92-111`); every gate check needs flags 0 and length 12 + payload
  (`MAVLink/Outbound.swift:264-265,718-719,885-886`).
- **SETUP_SIGNING** cannot be built or sent: no CRC_EXTRA for id 256 (`Frame.swift:58-66`), in no allowed list
  (`Outbound.swift:267-270,721,888`). Right as it is.
- **Identities**: 254/190 reading and safety settings, 255/190 flying (`Outbound.swift:177-178,640-641`); the Python
  tools send 255/190 (`mav_params.py:27-30`).
- **Size**: heartbeat 21 -> 34 B, RC override 30 -> 43 B, COMMAND_LONG 45 -> 58 B; LOG_DATA, the largest frame read,
  109 -> 122 B, still one 128-byte bridge packet (D46; DroneBridge splits only longer frames [S5]). The shared telemetry
  rates (`Outbound.swift:58-65`) are 67 frames/s: at least +0.87 kB/s on a 57600-baud link (about 5.76 kB/s) that carried
  2.94 kB/s in D46. Computed, not measured.

## 4. Threat model

**Today** any host that reaches the bridge commands the controller. DroneBridge does not authenticate: TCP 5760 takes
any client; any UDP sender joins its client list (D49, K23) and reaches the controller; its HTTP API answers the app's
requests, which carry no credential (`Outbound.swift:333-336`), and serves the Wi-Fi password in clear (K21). That is
every device on the bridge's own network (D47, D52), or on any LAN it joins as a station. Such a host can arm, change
mode, send RC override (system id is the only check, `GCS_Common.cpp:4177-4181`), write any parameter including the
failsafes, run motor tests, reboot; a forged heartbeat from system 255 keeps the GCS failsafe quiet after the real
ground station has died (`GCS_Common.cpp:4338-4345`).

**Signing would stop** all of that from a host without the key, replays included (residual above).

**Signing would not stop**: jamming or deauthentication; changes to the bridge through its HTTP API (DroneBridge checks
no signature; v2.4.1 also answers MAVLink PARAM_SET for its own settings, `main/db_mavlink_msgs.c` [S5]); reading
telemetry, parameters, logs; the K21 leak; a compromised phone or Mac holding the key; physical access (USB, or the
bridge's reset button, which restores its public factory network [S4]); forged RADIO_STATUS, accepted unsigned, which
can slow the controller's streams by up to 2 s (`GCS_Common.cpp:900-936`).

**"The aircraft protects itself" holds.** Rejected frames make a silent ground station: its heartbeats and overrides do
not count (`GCS_Common.cpp:4224,4343`), overrides lapse after `RC_OVERRIDE_TIME` 1.5 s, the GCS failsafe lands after
5 s (`ArduCopter/events.cpp:126-150`). The new risk is the reverse: a key or clock fault (timestamp going backwards,
two devices on one stream) looks like link loss and lands the aircraft. A key cannot change while armed.

## 5. Consequences for AeroDeck if implemented

- **Key**: 32 bytes from `SecRandomCopyBytes`, Keychain "this device only", not synchronised; never in Git, logs or
  screenshots. Second device: shown once as text/QR, or derived from a passphrase typed on both. The bridge's network
  credentials already live in the Keychain (D47, D70).
- **Outbound**: the gate keeps judging unsigned frames; a signer that takes only `ApprovedBytes` (gate-made,
  `Outbound.swift:96-111`) appends the 13 bytes in the channel just before sending (`Link/UDPChannel.swift:95-98`,
  `Link/TCPChannel.swift:65-66`). `OutboundLog` may keep signed frames: they hold no secret.
- **Inbound**: verify in `MAVLinkParser`, last timestamp per stream, count bad signatures. After a boot without GPS the
  controller's timestamp lags until its first signed input (`MH:206-208`): show early telemetry as "not verified", do not
  drop it. Expect unsigned RADIO_STATUS/heartbeats injected by the bridge [S4].
- **Timestamp**: max(wall clock, persisted + 1), +1 per frame, persisted every 30 s; a fixed link id per device, or
  the 16-stream table fills up until the controller reboots.
- **Reading needs the key**: parameter reads, log download, rate requests are commands and would be dropped; only
  default streams arrive. "Reading needs nothing" (`docs/ARCHITECTURE.md`) would change.
- **Python tools** (`fly_keys.py`, `mav_params.py`, `analytics/mav_logs.py`, `doctor/*`, `sitl_stage2.py`) are locked
  out unless they sign; one helper in `mav_params.Link.send` (stdlib `hashlib`, key file outside the repo) covers most.
  `mav_probe.py` wires to the bridge's port, so it needs the key too.
- **Recordings**: `lab/recordings/make_flight_vectors.py:403-404` records the reference pilot's writes, replayed byte
  for byte. Signing in the transport (after `FlightDrone.swift:217`) with no key in tests keeps them unchanged; signing
  gets its own fixed vectors (key, timestamp, link id) checked against pymavlink (`modules/mavlink/pymavlink/mavutil.py:907-925`).
- **Fake and SITL**: `AeroDeckFake` needs a verifying mode (`FakeAircraft.swift:99,137,396`). `aerodeck relay`/`sitl`
  use port 5760 (`core/Sources/aerodeck/main.swift:26,315`) = channel 0, which takes unsigned anyway: signing scenarios
  need 5762 and "wrong key -> silence -> LAND".
- **Lost key**: over USB any tool sends the all-zero key. USB data to the built aircraft is **not verified** (the
  firmware went in via the serial bootloader for lack of a data cable, D26); otherwise erase, reflash over that
  bootloader and restore parameters (inferred: a full erase clears the key area).

## 6. Options

| | A. No signing; harden the network | B. Signing; key set by a separate tool | C. Signing; app sets the key over Wi-Fi |
|---|---|---|---|
| Change | bridge only on its own access point with a long generated password (exists: D47, D52), never a station on a shared LAN; docs state that anyone on it can fly and read the password (K21) | a CLI sends SETUP_SIGNING over USB (or once over the bridge network, disarmed, before any key); app imports the key, signs, verifies; tools sign; no new gate write | B plus a gate case for SETUP_SIGNING behind its own permit, redacted in `OutboundLog` |
| Risk | the network password is the only lock | tools locked out; USB and DroneBridge with signed frames untested | key in clear over the Wi-Fi it protects; an app write that can lock the aircraft out |
| Effort | S | L (Core M, tools M, SITL/fake S) | L |
| Explicit yes for | network mode and password on the real bridge | design; key on the real controller; USB check | all of B plus the new write case |

**Recommendation: A now, then B**, once two bench checks pass: USB data to the controller works on the built aircraft
(recovery), and DroneBridge 2.4.1 passes signed frames unchanged both ways. A closes the widest door at no code cost; B
then authenticates every command without giving the app a key-writing path, keeping the gate's rule that the app cannot
build a dangerous write. C sends the key over the network it should protect. Implementing any option, and any change on
the real controller or bridge (a key, the network mode), is the decision of Belal Alswerki, maintainer.

## 7. Not verified

- DroneBridge 2.4.1 forwarding signed frames from Wi-Fi to the UART; reachability of its MAVLink PARAM_SET from Wi-Fi.
- USB data access to the controller on the assembled aircraft.
- How Mission Planner and MAVProxy turn a passphrase into the key.
- Telemetry overhead on the real link (computed only); the residual replay window (code reading only).
- That a parameter reset keeps the key (separate storage area: inferred).

## 8. Sources

- [S1] https://mavlink.io/en/guide/message_signing.html
- [S2] https://ardupilot.org/copter/docs/common-MAVLink2-signing.html
- [S3] https://ardupilot.org/mavproxy/docs/modules/signing.html
- [S4] https://dronebridge.gitbook.io/docs/dronebridge-for-esp32/configuration
- [S5] https://github.com/DroneBridge/ESP32/tree/v2.4.1/main (`db_serial.c`, `db_mavlink_msgs.c`)
- AeroDeck records: `docs/engineering/DECISIONS.md` (B4, D26, D46, D47, D49, D52, D70), `docs/engineering/BACKLOG.md` (K21, K23).
