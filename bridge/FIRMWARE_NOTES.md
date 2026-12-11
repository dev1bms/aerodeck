# ESP32-S3 bridge firmware

**DroneBridge for ESP32 v2.4.1 (stable)**, build `esp32s3`, flashed on 2026-12-05 to one of
Belal's five ESP32-S3 DevKitC clones (chip ESP32-S3 rev v0.2, 16 MB quad flash, 8 MB PSRAM,
USB port with a WCH CH343 bridge, seen on the Mac as `/dev/cu.usbmodem…`).

- Source: https://github.com/DroneBridge/ESP32/releases/tag/v2.4.1 (published 2026-09-12)
- File: `dronebridge-v2.4.1/DroneBridge_ESP32_v2_4_1_stable.zip`, 16 434 377 bytes,
  SHA-256 `6dde27e18cb7eedab530d95404a66f818f2d1c1d860bc250caf94157e0ef3f74`
- Licence: Apache-2.0 (GitHub repository metadata, read 2026-12-05). Personal use here; nothing
  is redistributed.
- Build chosen: `esp32s3` (log console on UART0, GPIO43/44, through the CH343 USB port). Not
  `esp32s3_USBSerial` (meant for a ground station) and not `esp32s3_noUARTConsole`.

## Flashing (reproducible)

Tools: `../.venv-tools` (Python 3.12, `esptool==5.6.0`, every dependency released on or before
2026-11-21, installed with `uv pip install --exclude-newer 2026-11-21`). Drone battery unplugged.

```bash
cd "~/3d printer/drone"
F=firmware/dronebridge-v2.4.1/extracted/DroneBridge_ESP32_v2_4_1_stable/esp32s3
P=/dev/cu.usbmodem<serial>        # this board; check with: ls /dev/cu.usbmodem*
.venv-tools/bin/python -m esptool --chip esp32s3 --port $P erase-flash
.venv-tools/bin/python -m esptool --chip esp32s3 --port $P -b 460800 --before default-reset --after hard-reset \
  write-flash --flash-mode dio --flash-size 2MB --flash-freq 80m \
  0x0 $F/bootloader.bin 0x8000 $F/partition-table.bin 0x10000 $F/db_esp32.bin 0x190000 $F/www.bin
```

These are the offsets and options of DroneBridge's own `flashing_instructions.txt` for the ESP32-S3.
The 2 MB header is theirs; the bootloader then warns that 16 MB were detected and uses 2 MB, which
is enough for its partitions.

## Result on 2026-12-05

- Before: the seller's LED demo ("RGB Demo", bootloader SHA-256 mismatch warning). Erased.
- After: write verified by esptool ("Hash of data verified" for all four images). Boot log read
  over USB: ESP-IDF v5.4.4, "App version: 2.4.1 (stable)", no error except the expected
  "Init UART socket aborted. TX GPIO == RX GPIO - Configure first!", then
  `WIFI_EVENT_AP_START (SSID: DroneBridge for ESP32 …)`, HTTP REST server started.
- Not verified from the Mac: the network name (macOS hides network names from command-line
  tools without location permission).

## Second board, 2026-12-07 (the one mounted on the drone)

Belal mounted a spare board (port `/dev/cu.usbmodem<serial>`, seller's RGB demo) instead of the
one flashed on 2026-12-05, and decided to keep it. Same commands with that port: erase 80 s, all four
images "Hash of data verified"; boot log: App version 2.4.1 (stable), `WIFI_EVENT_AP_START`, HTTP
server started. This is the drone's bridge from now on; the 2026-12-05 board (`...243981`) is a spare
that already carries DroneBridge.

## Settings still to make in its web page (Belal, phase 3)

Join the network "DroneBridge for ESP32" (factory password `dronebridge`, public), open
http://192.168.2.1/ (or http://dronebridge.local/), then set and save:

| Setting | Value | Why |
|---|---|---|
| UART TX pin | 17 | ESP32 GPIO17 -> FC `RX1` (WIRING row 14, D16) |
| UART RX pin | 18 | FC `TX1` -> ESP32 GPIO18 (WIRING row 13, D16) |
| Baud rate | 57600 | ArduCopter's default for SERIAL1 |
| RTS / CTS pins | 0 | no flow control wired |
| Serial protocol | MAVLink | check the page shows it; it is the factory value |
| Wi-Fi password | Belal's own, 8 characters or more | the factory one is public; never written in chat, docs or Git |

# Flight controller firmware (ArduCopter)

**Flashed on 2026-12-07 through the serial route below (written, read back, and confirmed running by its MAVLink heartbeat).**

- ArduCopter V4.7.3 (stable) for the target `MatekF405-TE`: commit `d9c5097c`, dated 2026-11-14;
  the file on the server is dated 2026-11-19 (HTTP `Last-Modified`), 18 days before the download.
- Source: https://firmware.ardupilot.org/Copter/stable-4.7.3/MatekF405-TE/arducopter_with_bl.hex
- File: `arducopter-4.7.3/arducopter_with_bl.hex`, 2 559 768 bytes,
  SHA-256 `c3ebdd35eccbcd30b8afcb435bf51290763dfaaac842b4aec4ea888020050f12`
  (computed here; no published checksum was found on the server to compare with).
- Converted with `intelhex` from `.venv-tools`: `arducopter-4.7.3/arducopter_with_bl.bin`,
  930 732 bytes, one segment 0x08000000-0x080E33AB, padding 0xFF,
  SHA-256 `3af5018ca4a2e10a90c05c9a26f64c21edf2d91060ef713866f74b06a4bf5270`. The strings
  `ArduCopter V4.7.3 (d9c5097c)` and `MatekF405-TE` are in the image.
- Tool: `dfu-util` 0.11 (Homebrew bottle, released 2021; `libusb` 1.0.30 was already installed),
  installed 2026-12-07 with Belal's permission. ArduPilot's page "Loading Firmware to Boards
  without an ArduPilot Compatible Bootloader" (read 2026-12-07) names STM32CubeProgrammer;
  `dfu-util` was chosen because it needs no vendor account and no Java. Same method: the
  `_with_bl` image is written over USB in DFU mode (BOOT held while the cable is plugged in).

Planned commands (board in DFU mode, no battery):

```bash
dfu-util -l                                   # expect 0483:df11, "STM32 BOOTLOADER"
dfu-util -a 0 -s 0x08000000 -D firmware/arducopter-4.7.3/arducopter_with_bl.bin
dfu-util -a 0 -s 0x08000000:930732 -U /tmp/readback.bin    # then compare with the .bin
```

## State on 2026-12-07

Not flashed: the Mac does not see the board. Findings so far (Belal at the bench, Mac side read
with `ioreg -p IOUSB` and `dfu-util -l`):

- The board's LED lights on a USB-A phone charger, so the board takes power.
- With USB-C to USB-C cables (Mac port or the hub's USB-C port) it gets no power; the same cable
  works with the ESP32 boards.
- The USB-A to USB-C cables tried so far carry power only (Belal).
- Needed: a USB-A to USB-C **data** cable in a USB-A port of the hub (Anker 552).

## Serial route (D26, pads of B4) - run on 2026-12-07

Result: bootloader 3.1 answered on `TX3`/`RX3` (ACK 0x79), chip id 0x413; mass erase and write of
`arducopter_with_bl.bin`, 930732 bytes in 122 s at 115200; `verify` read-back: 0 bad blocks, 102 s.
As wired by Belal: one soldered wire on `TX3`; `RX3` and `G` taken from the `SH1.0-8P_1` socket cable
(other six wire ends insulated); controller powered from the USB-A charger with BOOT held.
Lessons: no socket carries `TX3`; the bridge ESP32 must really be in reset (its factory firmware
prints `50%R/G/B` at 115200 otherwise); an exact echo of sent bytes means TX and RX are shorted.
First boot confirmed the same day with `mav_probe.py` on the same wires (SERIAL2, 57600): MAVLink 2
heartbeat, sysid 1, type 2 (quadrotor), autopilot 3 (ArduPilot); AUTOPILOT_VERSION 4.7.3, git d9c5097c.

No USB data cable reaches the board, so the image goes in through the chip's ROM serial
bootloader (ST AN3155: 8 data bits, even parity) on `TX3`/`RX3` (USART3, `PC10`/`PC11` in the
`MatekF405-TE` hwdef of Copter-4.7.3).

Wiring for the download (battery unplugged):

| From | To |
|---|---|
| spare ESP32-S3 board `RST` | its own `GND` (holds the ESP32 in reset: the board is only a CH343 USB-serial bridge) |
| controller wire `TX3` | ESP32 header pin `TX` (the bridge's receive line) |
| controller wire `RX3` | ESP32 header pin `RX` (the bridge's transmit line) |
| controller wire `G` | ESP32 `GND` |
| controller wire `5V` | not connected |
| ESP32 board | Mac, data cable |
| controller USB-C | USB-A phone charger, plugged in with BOOT held (power only) |

```bash
P=/dev/cu.usbmodemXXXX                       # the spare ESP32 board's CH343 port
.venv-tools/bin/python firmware/tools/stm32_uart_flash.py $P probe
.venv-tools/bin/python firmware/tools/stm32_uart_flash.py $P write  firmware/arducopter-4.7.3/arducopter_with_bl.bin
.venv-tools/bin/python firmware/tools/stm32_uart_flash.py $P verify firmware/arducopter-4.7.3/arducopter_with_bl.bin
# unplug the charger, plug it in again without BOOT, then:
.venv-tools/bin/python firmware/tools/mav_probe.py $P          # heartbeat on SERIAL2, 57600 by default
```

`firmware/tools/stm32_uart_flash.py` and `mav_probe.py` use pyserial only. Self-tests run on
2026-12-07 without hardware: CRC-16/MCRF4XX check value 0x6F91, frame build and parse round trip,
image split into 3636 blocks (193 empty ones are skipped after the mass erase).
