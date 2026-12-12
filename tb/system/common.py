"""Shared by all system tests: start the chip, talk to the host port, load programs."""
import os
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge, resume
from cocotb.triggers import ClockCycles, Timer

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))
import pgasm  # noqa: E402
from polyglot import Polyglot  # noqa: E402

CLK_PS = 16666                              # 60 MHz
NS = 1000


def program(name, **defines):
    return pgasm.assemble_file(os.path.join(ROOT, "programs", name + ".pga"), defines)


class Chip:
    """The chip on its board: 'pg' is the normal host driver, run from async code with call()."""

    def __init__(self, dut):
        self.dut = dut
        self.pg = Polyglot(resume(self.xfer))
        self.oe, self.val, self.ui = 0, 0, 0x1F

    async def start(self):
        d = self.dut
        d.sck.value = 0
        d.cs_n.value = 1
        d.mosi.value = 0
        d.ui_ext.value = 0x1F
        d.ext_oe.value = 0
        d.ext_pull.value = 0xFF
        d.ext_val.value = 0
        d.rst_n.value = 0
        cocotb.start_soon(Clock(d.clk, CLK_PS, unit="ps").start())
        await ClockCycles(d.clk, 5)
        d.rst_n.value = 1
        await ClockCycles(d.clk, 5)

    async def xfer(self, data, half_ps=40000):
        """One SPI transfer at 12.5 MHz, not aligned with the chip clock."""
        d = self.dut
        out = []
        d.cs_n.value = 0
        await Timer(60 * NS, "ps")
        for byte in data:
            got = 0
            for i in range(8):
                d.mosi.value = (byte >> (7 - i)) & 1
                await Timer(half_ps, "ps")
                got = got << 1 | int(d.uo.value[0])
                d.sck.value = 1
                await Timer(half_ps, "ps")
                d.sck.value = 0
            out.append(got)
        await Timer(60 * NS, "ps")
        d.cs_n.value = 1
        await Timer(100 * NS, "ps")
        return bytes(out)

    async def call(self, fn, *args, **kw):
        return await bridge(fn)(*args, **kw)

    # ---- the wires -----------------------------------------------------------------------
    def level(self, pin):
        if pin.startswith("uio"):
            return int(self.dut.uio.value[int(pin[3:])])
        return int(self.dut.uo.value[int(pin[2:])])

    def drive(self, pin, value):
        """Drive a wire from outside; value None lets go."""
        # kept here and not read back: a value written in this time step is not visible yet
        if pin.startswith("uio"):
            n = int(pin[3:])
            if value is None:
                self.oe &= ~(1 << n)
            else:
                self.oe |= 1 << n
                self.val = self.val & ~(1 << n) | (value << n)
            self.dut.ext_val.value = self.val
            self.dut.ext_oe.value = self.oe
        else:
            n = int(pin[2:]) - 3
            self.ui = self.ui & ~(1 << n) | (value << n)
            self.dut.ui_ext.value = self.ui


async def new_chip(dut):
    c = Chip(dut)
    await c.start()
    return c
