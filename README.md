# Tang Primer 25K FPGA Project Template

Reusable SystemVerilog template for the **Sipeed Tang Primer 25K** (Core SOM + Dock, `GW5A-LV25MG121NC1/I0`, `oss-cad-suite` + Verilator), featuring:
- Hardware-verified, removable UART register-bus debug bridge + 50 MHz BSRAM on-chip logic analyzer (`DEBUG=1` / `DEBUG=0`)
- Single-source-of-truth register map codegen (`regs.json` → `build/gen/reg_map.svh` + Python CLI)
- Master constraint references for both the **Dock baseboard** and the **raw Core SOM** (for custom PCBs)
- Opt-in **`ip/`** library combining proven upstream MIT git submodules (`CTU CAN FD`, `verilog-uart`, `verilog-i2c`, `verilog-axis`, `spi-master`, `spi-slave`) and small audited robotics primitives (`pwm`, `encoder`, `safety`, `clock`) — nothing in `ip/` is compiled unless enabled
- Multi-module Verilator unit tests (`.fst` traces for `surfer`), a Python HIL `unittest` suite, and a pinned Docker verification container (`Dockerfile`)

## Cloning & Starting a New Project (Fish Shell)

Because the proven IP cores under `ip/` are tracked as **git submodules**, always clone with `--recurse-submodules`:

```fish
git clone --recurse-submodules <this-repo-url> my-fpga-project
cd my-fpga-project
```

If you cloned without `--recurse-submodules` (or created a new repo via GitHub's **Use this template** button), initialize the submodules right after cloning:

```fish
git submodule update --init --recursive
```

*(If you cloned directly instead of using GitHub's template button and want a fresh git history: `rm -rf .git`, then re-run `git init -b main` or re-add only the submodules you need.)*

### Configure Your New Project
1. **Verify the baseline** locally (or in Docker to confirm the repo independent of your host OS):
   ```fish
   make check          # Host oss-cad-suite verification
   # or:
   make docker-build; and make docker-check
   ```
2. **Rename your project** and opt into any `ip/` modules in `Makefile`:
   ```makefile
   PROJECT             := my_project
   IP_MODULES          := pwm encoder safety
   THIRD_PARTY_MODULES := ctu_can_fd spi_slave spi_master i2c uart axis
   ```
3. **Refresh IDE indexing** so CLion / `slang-server` sees all enabled modules:
   ```fish
   make filelist
   ```
4. **Assign pins:** Copy and uncomment only the pins you wire from `constraints/tangprimer25k_dock_master.cst` (Dock) or `constraints/tangprimer25k_som_master.cst` (custom SOM PCB) into `constraints/tangprimer25k.cst`.
5. **Define your registers & probes:** Edit `regs.json` and wire the auto-generated `REG_*` constants and `ila_probe` bits in `src/top.sv`.
6. **Add tests:** Put per-module simulation tests in `sim/tb_<module>.sv` (`make test`) and hardware-in-the-loop assertions in `tests/test_hil.py` (`make hil`).

## Structure

**Reusable across projects (rarely/never need changes):**
- `Makefile` — Synthesis, P&R, bitstream packing, lint, unit tests, IP tests, timing/resource reports, JTAG flash, HIL tests, Docker verification
- `src/debug/` — Universal UART-to-register-bus bridge (`uart_rx.sv`, `uart_tx.sv`, `uart_reg_bridge.sv`) + on-chip BSRAM Logic Analyzer (`debug_ila.sv`, 2 BSRAMs, 25% pre-trigger, stripped with `DEBUG=0`)
- `src/common/` — Shared RTL primitives (`sync_2ff.sv`, `por_reset.sv`)
- `ip/` — Opt-in IP library (nothing compiled unless listed in `IP_MODULES` or `THIRD_PARTY_MODULES` in `Makefile`):
  - **Proven upstream MIT submodules (`THIRD_PARTY_MODULES`):**
    - `ip/ctu-can-fd` — **CTU CAN FD** (ISO 11898-1:2015 silicon-proven CAN 2.0 + CAN-FD up to 5 Mbps; exported to Verilog via `ghdl` with `make gen-ctu-can-fd`)
    - `ip/verilog-uart` — **Alex Forencich `verilog-uart`** (AXI-Stream UART TX/RX)
    - `ip/verilog-i2c` — **Alex Forencich `verilog-i2c`** (I2C Master, Slave, Init, Wishbone/AXI-Lite)
    - `ip/verilog-axis` — **Alex Forencich `verilog-axis`** (Sync/Async FIFOs, CDC, arbiters, COBS framing)
    - `ip/spi-master` — **Nandland `spi-master`** (all 4 SPI modes + multi-byte CS)
    - `ip/spi-slave` — **Nandland `spi-slave`** (all 4 SPI modes, dual-clock synchronized)
  - **Audited local robotics primitives (`IP_MODULES`):**
    - `ip/pwm/pwm_gen.sv` — Glitch-free shadow-buffered motor PWM with combinational E-stop kill
    - `ip/encoder/quad_encoder.sv` — 2-FF synchronized 4× quadrature decoder
    - `ip/safety/estop_watchdog.sv` — Pure-hardware latched E-stop + host heartbeat watchdog
    - `ip/clock/README.md` — `make pll` helper (`gowin_pll`)
- `constraints/tangprimer25k_debug.cst` — Onboard BL616 USB-UART pins (`B3` RX, `C3` TX), included only when `DEBUG=1`
- `constraints/tangprimer25k_dock_master.cst` — Full commented-out Dock baseboard pinout reference
- `constraints/tangprimer25k_som_master.cst` — Full commented-out Core SOM (`MBGA121N`, 86 balls) pinout for custom PCBs
- `tools/fpga_dbg.py` — Universal Python CLI and importable `FpgaDebug` class (reads `regs.json`)
- `tools/gen_regs.py` — Generates `build/gen/reg_map.svh` from `regs.json`
- `tools/report.py` — Compact utilization + Fmax summary from `build/pnr.log`
- `Dockerfile` + `.dockerignore` — Pinned `oss-cad-suite` (`2026-12-25`) verification container (`make docker-build` / `make docker-check`)
- `.slang/server.json` + `.editorconfig` — CLion / `slang-server` IDE integration
- `docs/pinout.md` — Tang Primer 25K pinout & reserved-pins safety cheat sheet
- `AGENTS.md` — Architecture, hardware traps, coding rules, and verification guide for AI coding agents & contributors
- `LICENSE` — MIT License

**Customize per cloned project:**
- `src/top.sv` — Your top-level RTL and `` `ifdef ENABLE_DEBUG `` register map
- `regs.json` — Named register map (drives both RTL `reg_map.svh` and `tools/fpga_dbg.py`)
- `constraints/tangprimer25k.cst` — Active pin constraints
- `sim/` — Top-level (`sim/tb_top.cpp`) and per-module SystemVerilog unit tests (`sim/tb_<mod>.sv`)
- `tests/test_hil.py` — Automated Hardware-in-the-Loop `unittest` suite

## Common Commands (Fish Shell)

```fish
make filelist          # Refresh .slang/build.f for CLion / slang-server
make lint              # Verilator -Wall static lint
make test              # Run project unit tests (sim/tb_*.sv + sim/tb_top.cpp)
make test-ip           # Run standalone Verilator unit tests for local ip/* blocks
make synth-third-party # Verify GW5A synthesis on all 6 proven ip/ submodules
make wave              # Open build/wave.fst in surfer (or WAVE=build/sim/ip_pwm/wave.fst)
make bit               # Build bitstream with DEBUG=1 (default)
make bit DEBUG=0       # Strip debug bridge + ILA completely (0 LUTs, 0 BSRAMs, frees B3/C3)
make report            # Print LUT/DFF/BSRAM utilization and Fmax summary
make check             # Full gate: lint + test + test-ip + DEBUG=0/1 builds + reports
make detect            # Confirm JTAG sees GW5A-25 (idcode 0x1281b)
make flash             # Load bitstream into volatile SRAM
make flash-persist     # Write bitstream to SPI flash
make ila               # Capture 50 MHz BSRAM ILA trace -> build/ila.vcd
make ila-wave          # Capture 50 MHz BSRAM ILA trace and open directly in surfer
make hil               # Run automated Python HIL test suite against the connected board
make docker-build      # Build pinned oss-cad-suite verification container
make docker-check      # Run clean 'make check' inside the verified Docker container
```

## Live UART Debug & HIL CLI

With `DEBUG=1` flashed to the board:

```fish
python3 tools/fpga_dbg.py regs                # Show regs.json table
python3 tools/fpga_dbg.py test                # Quick ID + scratchpad loopback check
python3 tools/fpga_dbg.py dump                # Read all registers
python3 tools/fpga_dbg.py write led_ctrl 3    # Force LED on
python3 tools/fpga_dbg.py write led_ctrl 0    # Resume autonomous blink
python3 tools/fpga_dbg.py capture --out build/ila.vcd
surfer build/ila.vcd                          # View real 50 MHz internal hardware signals
# Trigger 100 cycles before LED flips (cnt = 24,999,900 = 0x017D77DC) and open in surfer:
make ila-wave ILA_MASK=0x01FFFFFF ILA_VAL=0x017D77DC
```

### UART Protocol (`uart_reg_bridge.sv`)
8N1 ASCII, default `115200` baud (LF-terminated, CR ignored, hex case-insensitive):
- `R <addr_hex>\n` → `<DATA_HEX_8>\n`
- `W <addr_hex> <data_hex>\n` → `OK\n`
- Invalid command → `ERR\n`

## Verified Hardware Notes
- **Pins:** `clk` = `E2` (50 MHz), `led` = `A11`, `uart_rx` = `B3`, `uart_tx` = `C3` (all `LVCMOS33`).
- **Never open `/dev/ttyUSB0`:** Interface 0 on the Sipeed BL616 USB debugger is the JTAG MPSSE engine; opening it as a serial port wedges JTAG until you replug USB-C. Always use `/dev/ttyUSB1` (`*-if01-port0`).
- **Power-on reset:** Yosys one-hot encodes FSM state registers, which power up to all-zeros on GW5A. Use `por_reset` (wired in `src/top.sv`) so every FSM cleanly enters its reset state after configuration.
- **`gowin_pack`:** `Makefile` prefers `~/opt/oss-cad-suite/bin/gowin_pack` over any `~/.local/bin/gowin_pack` on `PATH` to keep `apycula` matched with `nextpnr-himbaechel`.

## License

Released under the [MIT License](LICENSE). See [AGENTS.md](AGENTS.md) for engineering rules, hardware safety constraints, and AI-agent conventions.
