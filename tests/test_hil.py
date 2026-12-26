#!/usr/bin/env python3
"""Hardware-in-the-Loop (HIL) test suite for the Tang Primer 25K template.

Run with:
  make hil
  python3 -m unittest discover -s tests -v
"""

from __future__ import annotations

import sys
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))

from fpga_dbg import FpgaDebug, find_default_port, load_regmap, parse_int  # noqa: E402


class TestBlinkHil(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        port = find_default_port()
        if not port:
            raise unittest.SkipTest("Sipeed Tang Primer 25K UART port not detected")
        cls.regmap = load_regmap(ROOT / "regs.json")
        cls.regs = {r["name"]: parse_int(r["addr"]) for r in cls.regmap["regs"]}
        baud = int(cls.regmap.get("default_baud", 115200))
        cls.dbg = FpgaDebug(port, baud=baud)

    @classmethod
    def tearDownClass(cls) -> None:
        if hasattr(cls, "dbg"):
            # Always leave LED in autonomous blink mode
            try:
                cls.dbg.write(cls.regs["led_ctrl"], 0)
            finally:
                cls.dbg.close()

    def test_design_id_and_version(self) -> None:
        expected_id = parse_int(self.regmap["design_id"])
        self.assertEqual(self.dbg.read(self.regs["design_id"]), expected_id)
        self.assertEqual(self.dbg.read(self.regs["version"]), 0x00010000)

    def test_scratchpad_loopback(self) -> None:
        addr = self.regs["scratch"]
        for pattern in (0xDEADBEEF, 0xA5A55A5A, 0x00000000):
            self.dbg.write(addr, pattern)
            self.assertEqual(self.dbg.read(addr), pattern)

    def test_led_override_control(self) -> None:
        ctrl = self.regs["led_ctrl"]
        status = self.regs["status"]

        self.dbg.write(ctrl, 0b11)  # override_en=1, val=1
        self.assertEqual(self.dbg.read(status) & 0b11, 0b11)

        self.dbg.write(ctrl, 0b10)  # override_en=1, val=0
        self.assertEqual(self.dbg.read(status) & 0b11, 0b10)

        self.dbg.write(ctrl, 0b00)  # release override
        self.assertEqual(self.dbg.read(status) & 0b10, 0b00)

    def test_autonomous_blink_rate(self) -> None:
        t0 = self.dbg.read(self.regs["toggles"])
        time.sleep(1.1)
        t1 = self.dbg.read(self.regs["toggles"])
        delta = (t1 - t0) & 0xFFFFFFFF
        # 1 Hz blink toggles every 0.5 s -> expect 2 toggles (+/- 1) over 1.1 s
        self.assertGreaterEqual(delta, 1, f"Expected toggles to advance, delta={delta}")
        self.assertLessEqual(delta, 4, f"Toggle rate unexpectedly fast, delta={delta}")

    def test_bsram_ila_50mhz_capture(self) -> None:
        samples = self.dbg.capture_ila(self.regmap, mask=0, val=0)
        self.assertEqual(len(samples), 512)
        # Verify cnt[24:0] increments by +1 every single 50 MHz (20 ns) clock cycle
        # (allowing at most one wrap from 24_999_999 -> 0 during the 10.24 us window)
        wraps = 0
        for i in range(len(samples) - 1):
            c0 = samples[i] & 0x1FFFFFF
            c1 = samples[i + 1] & 0x1FFFFFF
            if c1 == c0 + 1:
                continue
            if c0 == 24_999_999 and c1 == 0:
                wraps += 1
                continue
            self.fail(f"Non-contiguous 50 MHz sample at idx {i}: {c0} -> {c1}")
        self.assertLessEqual(wraps, 1)


if __name__ == "__main__":
    unittest.main()
