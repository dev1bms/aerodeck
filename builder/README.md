# AeroDeck Builder

How to build and commission an aircraft for AeroDeck. Today: the reference airframe Q450-P1.

| Document | What |
|---|---|
| [BUILD_PLAN.md](BUILD_PLAN.md) | phases, acceptance criteria, parts list, power and weight budget |
| [ASSEMBLY.md](ASSEMBLY.md) | assembly steps |
| [WIRING.md](WIRING.md) | wiring, pad by pad (diagram: `hardware/q450-p1/electronics/Q450_wiring.svg`) |
| [BENCH_TEST_PROPS_OFF.md](BENCH_TEST_PROPS_OFF.md) | the first power-up and motor checks, propellers off |

Commissioning tools in `tools/` (they change the aircraft: propellers off, read each header first):
`mav_level.py` (level calibration), `mav_compass_cal.py`, `mav_motor_test.py` (spins motors), `stm32_uart_flash.py`
(flashing the controller over UART). The tools share the transport in `bridge/tools/mav_params.py`.
