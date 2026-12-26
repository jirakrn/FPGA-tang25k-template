# Clock / PLL Helper (`gowin_pll`)

`oss-cad-suite` includes `gowin_pll` for generating GW5A `PLLA` wrappers.

Generate a PLL module from the project root:

```fish
make pll OUT_MHZ=100
```

This runs:

```fish
gowin_pll -d "GW5A-25 ES" -i 50 -o 100 -m pll_100m -f src/clock/pll_100m.sv
```

> **Important:** `gowin_pll` currently marks `GW5A-25 ES` as **untested** in Apicula. Before relying on a generated PLL for motor PWM or SPI timing, verify the actual output frequency with a counter register (via `fpga_dbg.py`) or an oscilloscope. For most Tang Primer 25K designs, staying on the single 50 MHz `E2` crystal clock domain avoids PLL and CDC complexity entirely.
