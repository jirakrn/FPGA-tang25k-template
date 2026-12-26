#!/usr/bin/env python3
"""Generate SystemVerilog register address constants from regs.json.

Single source of truth shared between RTL (build/gen/reg_map.svh) and
tools/fpga_dbg.py (regs.json).
"""

from __future__ import annotations

import argparse
import json
import re
from pathlib import Path


def sanitize_ident(name: str) -> str:
    ident = re.sub(r"[^A-Za-z0-9_]", "_", name).upper()
    if not ident or ident[0].isdigit():
        ident = "_" + ident
    return ident


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate reg_map.svh from regs.json")
    parser.add_argument("input", type=Path, help="Path to regs.json")
    parser.add_argument("output", type=Path, help="Output path (e.g. build/gen/reg_map.svh)")
    args = parser.parse_args()

    data = json.loads(args.input.read_text(encoding="utf-8"))
    design_id = int(data.get("design_id", "0x00000000"), 0)

    lines = [
        "// Auto-generated from regs.json by tools/gen_regs.py — do not edit by hand.",
        "`ifndef REG_MAP_SVH",
        "`define REG_MAP_SVH",
        "",
        f"localparam logic [31:0] REG_DESIGN_ID_VAL = 32'h{design_id:08X};",
        "",
    ]

    for reg in data.get("regs", []):
        name = sanitize_ident(reg["name"])
        addr = int(reg["addr"], 0)
        desc = reg.get("description", "")
        lines.append(f"localparam logic [7:0] REG_{name:<14} = 8'h{addr:02X}; // {desc}")

    lines.extend(["", "`endif // REG_MAP_SVH", ""])

    args.output.parent.mkdir(parents=True, exist_ok=True)
    new_text = "\n".join(lines)
    if not args.output.exists() or args.output.read_text(encoding="utf-8") != new_text:
        args.output.write_text(new_text, encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
