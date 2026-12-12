"""Runs the board tests on the harness RTL, through the same registers Linux uses on the board."""
import os
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge, resume
from cocotb.triggers import ClockCycles, RisingEdge

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
sys.path[:0] = [os.path.join(ROOT, "tools"), os.path.join(ROOT, "fpga")]
import loopback  # noqa: E402
import pgasm  # noqa: E402
from polyglot import Polyglot  # noqa: E402


def program(name, **defines):
    return pgasm.assemble_file(os.path.join(ROOT, "programs", name + ".pga"), defines)


class Bus:
    def __init__(self, dut):
        self.d = dut

    async def write(self, a, v):
        self.d.avs_address.value, self.d.avs_writedata.value, self.d.avs_write.value = a, v, 1
        await RisingEdge(self.d.clk)
        self.d.avs_write.value = 0

    async def read(self, a):
        self.d.avs_address.value, self.d.avs_read.value = a, 1
        await RisingEdge(self.d.clk)
        self.d.avs_read.value = 0
        await RisingEdge(self.d.clk)
        return int(self.d.avs_readdata.value)

    async def xfer(self, data):
        out = []
        await self.write(3, self.ctrl & ~1)
        for b in data:
            await self.write(2, b)
            while True:
                r = await self.read(2)
                if not r & 256:
                    break
            out.append(r & 255)
        await ClockCycles(self.d.clk, 4)
        await self.write(3, self.ctrl | 1)
        await ClockCycles(self.d.clk, 6)
        return bytes(out)


@cocotb.test()
async def board_tests(dut):
    b = Bus(dut)
    dut.avs_write.value = dut.avs_read.value = 0
    dut.reset.value = 1
    cocotb.start_soon(Clock(dut.clk, 16666, unit="ps").start())
    await ClockCycles(dut.clk, 5)
    dut.reset.value = 0
    await ClockCycles(dut.clk, 2)
    assert await b.read(0) == 0x504F4C59
    b.ctrl = 0x1F31                          # out of reset, uio0-1 and uio2-3 tied
    await b.write(3, b.ctrl)
    await ClockCycles(dut.clk, 10)
    pg = Polyglot(resume(b.xfer))

    def steps():
        assert pg.reg(0) == 0x50
        loopback.setup_all(pg, program)
        for _ in range(2):
            loopback.round_all(pg)
        assert pg.reg(6) & 0b01 == 0, "UART transmitter missed a deadline"
        loopback.setup_ethernet(pg, program)
        for n in (46, 100):
            loopback.round_ethernet(pg, n)
        loopback.setup_bridge(pg, program)
        loopback.round_bridge(pg)
    await bridge(steps)()
