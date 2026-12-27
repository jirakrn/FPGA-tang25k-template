# AGENTS.md — AI Agent & Engineering Guide

This repository is a reusable SystemVerilog FPGA template targeting the **Sipeed Tang Primer 25K** (Core SOM + Dock, Gowin `GW5A-LV25MG121NC1/I0`, family `GW5A-25A`) using the open-source **`oss-cad-suite`** toolchain.

Read this file before editing RTL, constraints, scripts, or the `Makefile`.

---

## 1. Hardware & Toolchain Baseline

- **FPGA:** Gowin `GW5A-LV25MG121NC1/I0` (`GW5A-25A`, package `MBGA121N`)
  - 23,040 LUT4 / 23,040 DFF (paired 1:1; 17,280 ALU & 2,880 SSRAM share the LUT4 fabric)
  - 56 BSRAM (1,008 Kbits), 28 DSP blocks (`27x18` or `56x 12x12`), 6 PLLA, 86 I/O balls (~75–76 user GPIOs)
  - 50 MHz crystal oscillator on pin `E2`, 3.3 V `LVCMOS33` I/O on Dock
- **Open-Source Build Pipeline (`oss-cad-suite` `2026-12-25`):**
  1. `yosys`: `read_verilog -sv -Ibuild/gen ...; synth_gowin -top top -family gw5a -json ...`
  2. `nextpnr-himbaechel`: `--device GW5A-LV25MG121NC1/I0 --freq 50 --vopt family=GW5A-25A --vopt cst=build/active.cst`
     - **DO NOT pass `--vopt cpu_as_gpio` to `nextpnr-himbaechel`** (unrecognized flag in this version).
  3. `gowin_pack`: `-d GW5A-25A --cpu_as_gpio -o build/<project>.fs build/<project>_pnr.json`
     - Prefer `~/opt/oss-cad-suite/bin/gowin_pack` over any `~/.local/bin/gowin_pack` on `PATH` so `apycula` matches `nextpnr-himbaechel`.
  4. `openFPGALoader`: `-b tangprimer25k build/<project>.fs` (volatile SRAM; add `-f` for SPI flash).
  5. `verilator` (lint + `.fst` simulation) + `slang` (strict SV linting / CLion LSP) + `surfer` (waveform viewer).
- **Host Shell:** Fish shell on Linux. Format user-facing shell commands for **Fish** (avoid Bash `cat << 'EOF'` heredocs; use `printf` or show file contents directly).

---

## 2. Hard Rules & Hardware Traps (Do Not Violate)

1. **Never open `/dev/ttyUSB0`:**
   On the Tang Primer 25K Dock's BL616 USB debugger, interface 0 (`/dev/ttyUSB0`, `*-if00-port0`) is the **JTAG MPSSE engine**. Opening it as a serial port wedges JTAG (`TDO is stuck at 0`) until USB-C is physically replugged. Always use interface 1: `/dev/serial/by-id/usb-SIPEED_USB_Debugger_*-if01-port0` (`/dev/ttyUSB1`).
2. **Always reset FSMs with a real synchronous power-on reset (`por_reset`):**
   Yosys one-hot encodes FSM `state` registers into `DFF`s that power up to all-zeros on `GW5A`. If `rst_n` is hardcoded to `1'b1`, Yosys optimizes away reset logic and hardware FSMs freeze in the illegal all-zero state — even though Verilator simulates binary encoding and passes! Always instantiate `por_reset` (as in `src/top.sv`) and pass `rst_n` to every FSM.
3. **Synchronize all asynchronous external inputs:**
   Every external pin (`uart_rx`, `can_rx`, SPI lines, quadrature encoders, E-stop, buttons) must pass through a 2-stage flip-flop synchronizer (`src/common/sync_2ff.sv`).
4. **Pure-hardware safety paths for E-stop:**
   Safety disable logic (e.g., `ip/pwm/pwm_gen.sv`, `ip/safety/estop_watchdog.sv`) must gate outputs combinationally on the active-low E-stop input so actuators disable immediately without waiting for synchronizer or FSM latency, in addition to latching the fault synchronously.
5. **Never assign outputs to reserved pins:**
   Before adding any pin to `constraints/tangprimer25k.cst`, cross-check against `constraints/tangprimer25k_dock_master.cst`, `constraints/tangprimer25k_som_master.cst`, or `docs/pinout.md`. Never drive JTAG (`C1`, `B1`, `A2`, `A3`), MSPI flash (`E6`, `E7`, `D6`, `E5`, `D5`, `E4`), or config (`D7`, `E8`, `D8`) pins.
6. **Dock buttons `S1` (`H11`) and `S2` (`H10`):**
   Active-high when pressed; always constrain with `PULL_MODE=DOWN` so they do not float when released.
7. **Always flash volatile SRAM (`make flash`) first:**
   Do not run `make flash-persist` (SPI flash) unless the user explicitly asks.

---

## 3. Repository Architecture & Conventions

| Path | Ownership | Purpose |
| :--- | :--- | :--- |
| `src/top.sv` | Project-specific | Top-level RTL, `por_reset`, and `` `ifdef ENABLE_DEBUG `` register map & ILA probes |
| `src/common/` | Reusable | Audited primitives (`por_reset.sv`, `sync_2ff.sv`) — auto-discovered by `Makefile` |
| `src/debug/` | Reusable | Universal UART register bridge (`uart_rx.sv`, `uart_tx.sv`, `uart_reg_bridge.sv`) + BSRAM ILA (`debug_ila.sv`) — compiled **only** when `DEBUG=1` |
| `ip/` (upstream submodules) | Proven upstream IP | MIT-licensed git submodules (`ip/ctu-can-fd`, `ip/verilog-uart`, `ip/verilog-i2c`, `ip/verilog-axis`, `ip/spi-master`, `ip/spi-slave`) — **not compiled** unless listed in `THIRD_PARTY_MODULES` in `Makefile` |
| `ip/<name>/` (local) | Opt-in local primitives | Audited small blocks (`pwm`, `encoder`, `safety`, `clock`) — **not compiled** unless listed in `IP_MODULES` in `Makefile` |
| `constraints/` | Base + master refs | Active `tangprimer25k.cst` + `tangprimer25k_debug.cst` (`B3`/`C3`, `DEBUG=1` only) + commented-out `*_dock_master.cst` and `*_som_master.cst` |
| `regs.json` | Single source of truth | Register map + `ila_probes` bit slices; `tools/gen_regs.py` generates `build/gen/reg_map.svh` (`REG_*` constants) |
| `sim/` | Project sims | `tb_top.cpp` (top-level + UART bridge bit-bang) + `tb_*.sv` (isolated Verilator `--binary` unit tests) |
| `tests/test_hil.py` | Hardware-in-the-Loop | Standard-library `unittest` suite run against the connected board via `make hil` |
| `tools/` | Reusable host CLI | `fpga_dbg.py` (CLI + `FpgaDebug` class + VCD ILA dumper), `gen_regs.py`, `report.py` |
| `Dockerfile` | Reproducible CI/build | Pinned `oss-cad-suite` (`2026-12-25`) verification container (`make docker-check`) |

### Key Coding Rules
- **Single clock domain:** Prefer synchronous design on the single 50 MHz `clk` domain unless a PLL is genuinely required.
- **Keep `DEBUG=0` working:** Every debug port, register, and `debug_ila` hook in `src/top.sv` must live inside `` `ifdef ENABLE_DEBUG ``. With `DEBUG=0`, debug logic must compile to **0 LUTs, 0 BSRAMs, and free `B3`/`C3`**.
- **Never hardcode register addresses in RTL:** Edit `regs.json`, include `reg_map.svh`, and reference `REG_<NAME>` constants.
- **Zero-warning SystemVerilog (`verilator --lint-only -Wall` + `slang --lint-only -Weverything`):**
  - Do not use declaration initializers (`logic x = 0;`) on procedurally driven registers (triggers Verilator `PROCASSINIT`).
  - Use `localparam int` (not `int unsigned`) when assigning `$clog2(...)` (avoids `slang` `-Wsign-conversion`).
  - Explicitly handle every enum value in `case` statements.
  - Never use `1'sb1` for `+1` on signed counters (`1'sb1` evaluates to `-1`); use an explicit typed `ONE` localparam.
  - Do not put `` `timescale `` in `.sv` files (`Makefile` passes `--timescale 1ns/1ps` to Verilator).
  - In `.sv` testbenches, wait `#1` after `@(posedge clk)` before clearing single-cycle pulses (or drive on `negedge`) to prevent Verilator active-region races.
- **When adding/removing `.sv` files or changing `IP_MODULES`/`THIRD_PARTY_MODULES`:** Run `make filelist` to regenerate `.slang/build.f` so CLion's `slang-server` stays in sync.

---

## 4. Required Verification Workflow

Run these checks before declaring RTL or build changes complete:

1. **Refresh IDE filelist & strict `slang` lint** (if `slang` is available):
   ```fish
   make filelist
   slang --lint-only -Weverything -f .slang/build.f
   ```
2. **Full local verification gate:**
   ```fish
   make check
   ```
   This runs `lint DEBUG=0`, `lint DEBUG=1`, `test DEBUG=1` (all `sim/tb_*.sv` + `sim/tb_top.cpp`), `test-ip` (all `ip/*/tb_*.sv`), `bit DEBUG=0` + `report`, and `bit DEBUG=1` + `report`.
3. **Container verification** (when changing `Makefile`, `Dockerfile`, or host tooling):
   ```fish
   make docker-check
   ```
4. **Hardware verification** (when a Tang Primer 25K is connected):
   ```fish
   make flash
   make hil
   ```
   Optional: `make ila-wave` to capture 512 samples at 50 MHz into `build/ila.vcd` and inspect in `surfer`.
