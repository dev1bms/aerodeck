# AeroDeck Bridge

The link between the aircraft and the ground: an ESP32-S3 running **DroneBridge for ESP32** (upstream, Apache-2.0,
not forked here) as a transparent bridge between the flight controller's UART (57600 baud, MAVLink 2) and Wi-Fi
(TCP 5760, UDP 14550, its HTTP API on port 80).

| Path | What |
|---|---|
| [FIRMWARE_NOTES.md](FIRMWARE_NOTES.md) | how the reference aircraft's bridge and controller firmware were chosen, flashed and checked |
| `tools/mav_params.py` | MAVLink over the system `nc`: `get`, `set` (with read-back), `dump`, `health` (sensor health); the transport the other tools share |
| `tools/find_drone.py` | finds the bridge: last address, `dronebridge.local`, then the bridge's own network |

```bash
python3 bridge/tools/mav_params.py dronebridge.local health
python3 bridge/tools/mav_params.py dronebridge.local get FS_THR_ENABLE
```

Writing a parameter changes the aircraft: props off, disarmed, and only values you have reviewed. DroneBridge's
factory network is "DroneBridge for ESP32" at 192.168.2.1; change its password before you fly.
