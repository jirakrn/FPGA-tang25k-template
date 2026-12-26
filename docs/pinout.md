# Sipeed Tang Primer 25K Dock Pinout Reference

Board: **Tang Primer 25K Core SOM + Dock** (`GW5A-LV25MG121NC1/I0`, 3.3 V `LVCMOS33` I/O).

> **Safety rule:** Always verify pin assignments against the official `Tang_Primer_25K_Dock_60033` schematic before assigning a new output pin. Never drive a pin that is externally tied to a voltage rail, button without series resistance, or configuration net.

## Verified Core & Debug Pins

| Signal | FPGA Pin | Bank / Net | Notes |
| :--- | :--- | :--- | :--- |
| 50 MHz Crystal | `E2` | `GCLK` | Primary system clock (`PULL_MODE=NONE`) |
| Status LED | `A11` | `IOL14A` | Verified LED/output pin (shared with PMOD J6 pin 9) |
| Debugger UART RX | `B3` | `IOB56A` | FPGA RX ← BL616 TX (`/dev/ttyUSB1`, `PULL_MODE=UP`) |
| Debugger UART TX | `C3` | `IOB56B` | FPGA TX → BL616 RX (`/dev/ttyUSB1`, `DRIVE=8`) |
| User Button S1 | `H11` | `IOT3A` | Dock tactile button (always synchronize via `sync_2ff`) |

## PMOD Headers (3.3 V `LVCMOS33`)

> Pins 1/7 are `+3V3`, pins 2/8 are `GND` (check your PMOD cable orientation against the Dock silkscreen!).

### PMOD J4
- Pin 3: `K1` · Pin 4: `L2` · Pin 5: `L5` · Pin 6: `K5`
- Pin 9: `J4` · Pin 10: `G2` · Pin 11: `L4` (GCLK) · Pin 12: `GND`

### PMOD J5 *(Dedicated bank IOs — great for SPI / CAN / Encoders)*
- Pin 3: `C10` · Pin 4: `C11` · Pin 5: `B10` · Pin 6: `B11`
- Pin 9: `D10` · Pin 10: `D11` · Pin 11: `G10` · Pin 12: `G11`

### PMOD J6
- Pin 3: `L11` · Pin 4: `E10` · Pin 5: `E11` · Pin 6: `A10`
- Pin 9: `A11` *(used by template `led`)* · Pin 10: `K7` · Pin 11: `L7` · Pin 12: `L10`

## Pins to Avoid (Reserved / Configuration / Special Purpose)

Do **not** assign general-purpose RTL outputs to these pins unless you intentionally reconfigure dual-purpose options in `gowin_pack`:

| Pins | Function | Why Avoid |
| :--- | :--- | :--- |
| `C1`, `B1`, `A2`, `A3` | JTAG (`TCK`, `TMS`, `TDO`, `TDI`) | Used by BL616 debugger / `openFPGALoader` |
| `D7` | `DONE` | Configuration done status / LED |
| `E8` | `READY` | Configuration ready / USB-A pull net |
| `D8` | `RECONFIG_N` | Reconfiguration trigger |
| `B3`, `C3` | Onboard BL616 UART | Reserved while `DEBUG=1` (freed when `DEBUG=0`) |
| Core MSPI pins | Onboard 64 Mbit SPI Flash | Required for persistent flash boot (`make flash-persist`) |

## USB Debugger Serial Nodes (Linux)
- `/dev/ttyUSB0` (`*-if00-port0`) — **JTAG MPSSE interface.** Never open as a serial port (wedges JTAG until USB-C is replugged).
- `/dev/ttyUSB1` (`*-if01-port0`) — **Onboard USB-UART bridge.** Auto-detected by `tools/fpga_dbg.py`.
