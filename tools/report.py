#!/usr/bin/env python3
"""Print a concise utilization and timing summary from build/pnr.log."""

from __future__ import annotations

import re
import sys
from pathlib import Path


def main() -> int:
    log_path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("build/pnr.log")
    if not log_path.exists():
        print(f"No P&R log found at {log_path}. Run 'make bit' first.", file=sys.stderr)
        return 1

    text = log_path.read_text(encoding="utf-8", errors="replace")

    resources = ["IOB", "LUT4", "DFF", "ALU", "BSRAM", "MULT12X12", "PLLA"]
    found: dict[str, tuple[str, str, str]] = {}
    for res in resources:
        m = re.search(rf"Info:\s+{res}:\s+(\d+)/\s*(\d+)\s+(\d+%)", text)
        if m:
            found[res] = (m.group(1), m.group(2), m.group(3))

    fmax_matches = re.findall(
        r"Info:\s+Max frequency for clock '([^']+)':\s+([\d.]+)\s+MHz\s+\((PASS|FAIL) at ([\d.]+) MHz\)",
        text,
    )

    print("=== Build Report (Tang Primer 25K / GW5A-25A) ===")
    for res in resources:
        if res in found:
            used, total, pct = found[res]
            print(f"  {res:<10} {used:>6} / {total:<6} ({pct})")

    if fmax_matches:
        print("Timing:")
        for clk, fmax, status, target in fmax_matches:
            print(f"  {clk}: {fmax} MHz [{status} @ {target} MHz]")
    else:
        print("Timing: (no clock frequency report found)")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
