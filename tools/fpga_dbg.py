#!/usr/bin/env python3
"""Universal CLI & Python library for the UART register-bus debug bridge & ILA.

Works unmodified across projects; customize only regs.json per project.
Protocol (matches src/debug/uart_reg_bridge.sv):
  R <addr_hex>\\n             -> <DATA_HEX_8>\\n
  W <addr_hex> <data_hex>\\n  -> OK\\n
"""

from __future__ import annotations

import argparse
import glob
import json
import sys
import time
from pathlib import Path
from typing import Any

import serial


def find_default_port() -> str | None:
    matches = sorted(glob.glob("/dev/serial/by-id/usb-SIPEED_USB_Debugger_*-if01-port0"))
    return matches[0] if matches else None


def parse_int(text: str) -> int:
    return int(text, 0)


def load_regmap(path: Path | None) -> dict[str, Any]:
    if path is None:
        candidate = Path("regs.json")
        if not candidate.exists():
            return {"regs": []}
        path = candidate
    return json.loads(path.read_text(encoding="utf-8"))


class FpgaDebug:
    def __init__(self, port: str, baud: int = 115200, timeout: float = 0.5) -> None:
        self.port = port
        self.baud = baud
        self.ser = serial.Serial(port=port, baudrate=baud, timeout=timeout)
        self.ser.reset_input_buffer()

    def close(self) -> None:
        self.ser.close()

    def __enter__(self) -> "FpgaDebug":
        return self

    def __exit__(self, *_: object) -> None:
        self.close()

    def _command(self, line: str) -> str:
        self.ser.write((line.strip() + "\n").encode("ascii"))
        self.ser.flush()
        resp = self.ser.readline().decode("ascii", errors="replace").strip()
        if not resp:
            raise TimeoutError(f"No response from {self.port} for command '{line}'")
        if resp == "ERR":
            raise RuntimeError(f"FPGA returned ERR for command '{line}'")
        return resp

    def read(self, addr: int) -> int:
        if not (0 <= addr <= 0xFF):
            raise ValueError(f"Address out of range (0x00..0xFF): {addr:#x}")
        resp = self._command(f"R {addr:02X}")
        return int(resp, 16)

    def write(self, addr: int, value: int) -> None:
        if not (0 <= addr <= 0xFF):
            raise ValueError(f"Address out of range (0x00..0xFF): {addr:#x}")
        if not (0 <= value <= 0xFFFFFFFF):
            raise ValueError(f"Value out of range (32-bit unsigned): {value:#x}")
        resp = self._command(f"W {addr:02X} {value:08X}")
        if resp != "OK":
            raise RuntimeError(f"Unexpected write response: {resp!r}")

    def capture_ila(
        self,
        regmap: dict[str, Any],
        mask: int = 0,
        val: int = 0,
        force: bool = False,
        timeout: float = 5.0,
    ) -> list[int]:
        """Arm the on-chip BSRAM ILA, wait for trigger/done, and read all samples."""
        by_name = {r["name"]: parse_int(r["addr"]) for r in regmap.get("regs", [])}
        a_ctrl = by_name.get("ila_ctrl", 0x10)
        a_stat = by_name.get("ila_status", 0x11)
        a_mask = by_name.get("ila_trig_mask", 0x12)
        a_val = by_name.get("ila_trig_val", 0x13)
        a_data = by_name.get("ila_data", 0x14)

        self.write(a_mask, mask)
        self.write(a_val, val)
        self.write(a_ctrl, 0x01)  # arm
        if force:
            self.write(a_ctrl, 0x02)  # force_trig

        deadline = time.monotonic() + timeout
        depth = 0
        while True:
            st = self.read(a_stat)
            done = bool((st >> 2) & 1)
            depth = (st >> 4) & 0xFFF
            if done:
                break
            if time.monotonic() > deadline:
                raise TimeoutError(f"ILA capture timed out (status=0x{st:08X})")
            time.sleep(0.01)

        if depth == 0:
            raise RuntimeError(f"ILA reported depth=0 (status=0x{st:08X})")

        self.write(a_ctrl, 0x04)  # reset_rd to sample 0
        return [self.read(a_data) for _ in range(depth)]


def write_vcd(
    samples: list[int],
    out_path: Path,
    regmap: dict[str, Any],
) -> None:
    """Write captured 32-bit ILA samples to a VCD waveform readable by Surfer/GTKWave."""
    probes = regmap.get("ila_probes") or [{"name": "probe", "msb": 31, "lsb": 0}]
    clk_hz = int(regmap.get("clk_freq_hz", 50_000_000))
    half_period_ns = max(1, round(1e9 / (2.0 * clk_hz)))

    # Assign printable VCD 1-char IDs starting at '!' (ASCII 33)
    clk_id = "!"
    probe_defs: list[tuple[str, str, int, int, int]] = []
    for idx, p in enumerate(probes):
        msb = int(p["msb"])
        lsb = int(p["lsb"])
        width = msb - lsb + 1
        vid = chr(34 + idx)
        probe_defs.append((vid, p["name"], msb, lsb, width))

    lines = [
        "$version fpga_dbg.py ILA capture $end",
        "$timescale 1ns $end",
        "$scope module ila $end",
        f"$var wire 1 {clk_id} clk $end",
    ]
    for vid, name, _msb, _lsb, width in probe_defs:
        lines.append(f"$var wire {width} {vid} {name} $end")
    lines.extend(["$upscope $end", "$enddefinitions $end"])

    for i, word in enumerate(samples):
        t_rise = i * 2 * half_period_ns
        t_fall = t_rise + half_period_ns
        lines.append(f"#{t_rise}")
        lines.append(f"1{clk_id}")
        for vid, _name, _msb, lsb, width in probe_defs:
            field = (word >> lsb) & ((1 << width) - 1)
            if width == 1:
                lines.append(f"{field}{vid}")
            else:
                lines.append(f"b{field:0{width}b} {vid}")
        lines.append(f"#{t_fall}")
        lines.append(f"0{clk_id}")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def resolve_addr(spec: str, regmap: dict[str, Any]) -> tuple[str, int]:
    for reg in regmap.get("regs", []):
        if reg["name"] == spec:
            return reg["name"], parse_int(reg["addr"])
    addr = parse_int(spec)
    return f"0x{addr:02X}", addr


def cmd_regs(regmap: dict[str, Any]) -> int:
    regs = regmap.get("regs", [])
    if not regs:
        print("No registers defined (missing or empty regs.json).")
        return 0
    design = regmap.get("design", "unknown")
    print(f"Design: {design} (expected ID: {regmap.get('design_id', 'n/a')})")
    print(f"{'Addr':<6} {'Name':<14} {'Access':<7} Description")
    print("-" * 68)
    for r in regs:
        print(f"{r['addr']:<6} {r['name']:<14} {r.get('access', '?'):<7} {r.get('description', '')}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Universal FPGA UART debug & ILA CLI")
    parser.add_argument("--port", help="Serial port (default: auto-detect Sipeed if01)")
    parser.add_argument("--baud", type=int, help="Baud rate (default: regs.json or 115200)")
    parser.add_argument("--regs", type=Path, help="Path to regs.json (default: ./regs.json)")

    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("regs", help="List registers from regs.json")
    sub.add_parser("ping", help="Read design_id register (0x00)")
    sub.add_parser("dump", help="Read and print all registers in regs.json")
    sub.add_parser("test", help="Run quick HIL sanity check (ID + scratchpad loopback)")

    p_read = sub.add_parser("read", help="Read a register by name or hex address")
    p_read.add_argument("target", help="Register name or address (e.g. led_ctrl or 0x03)")

    p_write = sub.add_parser("write", help="Write a 32-bit value to a register")
    p_write.add_argument("target", help="Register name or address")
    p_write.add_argument("value", help="Value (decimal or 0x... hex)")

    p_cap = sub.add_parser("capture", help="Capture on-chip BSRAM ILA trace to VCD")
    p_cap.add_argument("--mask", default="0", help="32-bit trigger mask (default: 0 = immediate)")
    p_cap.add_argument("--val", default="0", help="32-bit trigger match value (default: 0)")
    p_cap.add_argument("--force", action="store_true", help="Force trigger immediately after arming")
    p_cap.add_argument("--timeout", type=float, default=5.0, help="Trigger wait timeout in seconds")
    p_cap.add_argument("--out", type=Path, default=Path("build/ila.vcd"), help="Output VCD path")

    args = parser.parse_args(argv)
    regmap = load_regmap(args.regs)

    if args.cmd == "regs":
        return cmd_regs(regmap)

    port = args.port or find_default_port()
    if not port:
        print("Error: could not auto-detect Sipeed UART port. Pass --port /dev/ttyUSB1.", file=sys.stderr)
        return 1
    baud = args.baud or int(regmap.get("default_baud", 115200))

    with FpgaDebug(port, baud=baud) as dbg:
        if args.cmd == "ping":
            val = dbg.read(0x00)
            ascii_tag = val.to_bytes(4, "big").decode("ascii", errors="replace")
            print(f"design_id = 0x{val:08X} ('{ascii_tag}')")
            expected = regmap.get("design_id")
            if expected and val != parse_int(expected):
                print(f"WARNING: expected {expected}", file=sys.stderr)
                return 1
            return 0

        if args.cmd == "read":
            name, addr = resolve_addr(args.target, regmap)
            val = dbg.read(addr)
            print(f"{name} (0x{addr:02X}) = 0x{val:08X} ({val})")
            return 0

        if args.cmd == "write":
            name, addr = resolve_addr(args.target, regmap)
            val = parse_int(args.value)
            dbg.write(addr, val)
            print(f"Wrote {name} (0x{addr:02X}) <- 0x{val:08X}")
            return 0

        if args.cmd == "dump":
            for r in regmap.get("regs", []):
                if r.get("access") == "wo" or r["name"] == "ila_data":
                    continue
                addr = parse_int(r["addr"])
                val = dbg.read(addr)
                print(f"{r['addr']:<6} {r['name']:<14} = 0x{val:08X} ({val})")
            return 0

        if args.cmd == "capture":
            samples = dbg.capture_ila(
                regmap,
                mask=parse_int(args.mask),
                val=parse_int(args.val),
                force=args.force,
                timeout=args.timeout,
            )
            write_vcd(samples, args.out, regmap)
            print(f"Captured {len(samples)} samples -> {args.out}")
            return 0

        if args.cmd == "test":
            did = dbg.read(0x00)
            expected = regmap.get("design_id")
            print(f"design_id = 0x{did:08X}")
            if expected and did != parse_int(expected):
                print(f"FAIL: design_id mismatch (expected {expected})", file=sys.stderr)
                return 1

            scratch = next((r for r in regmap.get("regs", []) if r["name"] == "scratch"), None)
            if scratch:
                addr = parse_int(scratch["addr"])
                for pat in (0xDEADBEEF, 0x12345678, 0x00000000):
                    dbg.write(addr, pat)
                    got = dbg.read(addr)
                    if got != pat:
                        print(f"FAIL: scratch loopback 0x{pat:08X} != 0x{got:08X}", file=sys.stderr)
                        return 1
                print("PASS: scratchpad loopback (3 patterns)")
            print("PASS: HIL sanity test complete")
            return 0

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
