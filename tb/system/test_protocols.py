"""Every protocol program against a model of a real device. The models are written from the
protocol documents and share no code with the chip programs."""
import random

import cocotb
from cocotb.triggers import Edge, First, Timer
from cocotb.utils import get_sim_time

from common import NS, new_chip, program


async def wait_level(chip, pin, level, step_ps=2000, limit_us=3000):
    n = limit_us * 1000000 // step_ps
    while chip.level(pin) != level:
        await Timer(step_ps, "ps")
        n -= 1
        assert n, "timeout: %s never became %d" % (pin, level)


# ---- host port -------------------------------------------------------------------------------
@cocotb.test()
async def host_port(dut):
    """Registers, program memory, data memory and interrupt over SPI."""
    c = await new_chip(dut)
    pg = c.pg

    def steps():
        assert pg.reg(0) == 0x50
        assert pg.reg(1) == 8
        words = [random.getrandbits(16) for _ in range(256)]
        pg.load(3, words)
        assert pg.read_program(3, 256) == words
        data = bytes(random.getrandbits(8) for _ in range(300))
        pg.mem_write(0x123, data)
        assert pg.mem_read(0x123, 300) == data
        for r in list(range(0x10, 0x1E)) + list(range(0x20, 0x30)):
            v = random.getrandbits(8)
            pg.reg(r, v)
            assert pg.reg(r) == v
    await c.call(steps)


# ---- UART ------------------------------------------------------------------------------------
async def uart_listen(chip, pin, count, bit_ps):
    got = []
    for _ in range(count):
        await wait_level(chip, pin, 1)
        await wait_level(chip, pin, 0)
        await Timer(bit_ps // 2, "ps")
        assert chip.level(pin) == 0
        v = 0
        for i in range(8):
            await Timer(bit_ps, "ps")
            v |= chip.level(pin) << i
        await Timer(bit_ps, "ps")
        assert chip.level(pin) == 1, "stop bit"
        got.append(v)
    return bytes(got)


async def uart_talk(chip, pin, data, bit_ps):
    for b in data:
        for bit in [0] + [(b >> i) & 1 for i in range(8)] + [1]:
            chip.drive(pin, bit)
            await Timer(bit_ps, "ps")


@cocotb.test()
async def uart(dut):
    """UART transmit and receive at the same time, 1 Mbaud, receiver clock 2% off."""
    c = await new_chip(dut)
    pg = c.pg
    tx = bytes(random.getrandbits(8) for _ in range(12)) + b"\x00\xff"
    rx = bytes(random.getrandbits(8) for _ in range(12)) + b"\xff\x00"

    def setup():
        pg.out("uo2", 0, 0)
        pg.inp(1, 0, "ui3")
        pg.load(0, program("uart_tx", PERIOD=60, FRAC=0))
        pg.load(1, program("uart_rx", PERIOD=60, FRAC=0))
        pg.start(0, 1)
    await c.call(setup)
    listen = cocotb.start_soon(uart_listen(c, "uo2", len(tx), 1000 * NS))
    talk = cocotb.start_soon(uart_talk(c, "ui3", rx, 1020 * NS))
    await c.call(pg.send, 0, tx)
    assert await listen == tx
    await talk
    assert await c.call(pg.recv, 1, len(rx)) == rx
    assert await c.call(pg.reg, 6) == 0, "a deadline was missed"


# ---- SPI -------------------------------------------------------------------------------------
async def spi_target(chip, cpol, cpha, replies, seen):
    """SPI device on uio0=SCK, uio1=MOSI, uio2=CS_n, ui3=MISO."""
    for reply in replies:
        await wait_level(chip, "uio2", 0)
        assert chip.level("uio0") == cpol, "clock must rest at CPOL when CS falls"
        v = 0
        for i in range(8 * len(reply)):
            bit = (reply[i // 8] >> (7 - i % 8)) & 1
            if cpha == 0:
                chip.drive("ui3", bit)
                await wait_level(chip, "uio0", 1 - cpol)
                v = v << 1 | chip.level("uio1")
                await wait_level(chip, "uio0", cpol)
            else:
                await wait_level(chip, "uio0", 1 - cpol)
                chip.drive("ui3", bit)
                await wait_level(chip, "uio0", cpol)
                v = v << 1 | chip.level("uio1")
        await wait_level(chip, "uio2", 1)
        seen.append(v.to_bytes(len(reply), "big"))


@cocotb.test()
async def spi(dut):
    """SPI controller in all four modes at 5 MHz."""
    c = await new_chip(dut)
    pg = c.pg
    for mode in range(4):
        cpol, cpha = mode >> 1, mode & 1

        def setup():
            pg.load(2, program("spi_host", CPOL=cpol, CPHA=cpha))
            pg.out("uio0", 2, 4)
            pg.out("uio1", 2, 0)
            pg.out("uio2", 2, 1)
            pg.inp(2, 0, "ui3")
            pg.start(2)
        await c.call(setup)
        await Timer(1000 * NS, "ps")
        out = [bytes(random.getrandbits(8) for _ in range(n)) for n in (1, 5)]
        back = [bytes(random.getrandbits(8) for _ in range(n)) for n in (1, 5)]
        seen = []
        dev = cocotb.start_soon(spi_target(c, cpol, cpha, back, seen))
        for o, b in zip(out, back):
            await c.call(pg.send, 2, bytes([len(o)]) + o)
            assert await c.call(pg.recv, 2, len(o)) == b, "mode %d" % mode
        await dev
        assert seen == out, "mode %d" % mode


# ---- I2C -------------------------------------------------------------------------------------
class I2cMemory:
    """24C02-style memory on uio0=SDA, uio1=SCL. Can hold the clock low (stretching)."""

    def __init__(self, chip, address, stretch_ps=0, sda="uio0", scl="uio1"):
        self.c, self.address, self.stretch = chip, address, stretch_ps
        self.sda, self.scl = sda, scl
        self.mem = bytearray(256)
        self.ptr = 0
        self.task = cocotb.start_soon(self.run())

    def low(self, pin, on):
        self.c.drive(pin, 0 if on else None)

    async def bit(self):
        """Next clock pulse: returns 0, 1, 'S' or 'P'. Ends with SCL low."""
        c = self.c
        await wait_level(c, self.scl, 1, limit_us=100000)
        v = c.level(self.sda)
        while c.level(self.scl):
            if c.level(self.sda) != v:
                return "P" if v == 0 else "S"
            await Timer(5000, "ps")
        if self.stretch:
            self.low(self.scl, True)         # released later, when the answer is already out
            cocotb.start_soon(self.release())
        return v

    async def release(self):
        await Timer(self.stretch, "ps")
        self.low(self.scl, False)

    async def byte(self):
        v = 0
        for _ in range(8):
            b = await self.bit()
            if b in ("S", "P"):
                return b
            v = v << 1 | b
        return v

    async def answer(self, bit):
        await Timer(100 * NS, "ps")
        self.low(self.sda, bit == 0)
        r = await self.bit()
        await Timer(100 * NS, "ps")
        return r

    async def run(self):
        ev = "P"
        while True:
            while ev != "S":
                ev = await self.bit()
            await wait_level(self.c, self.scl, 0, limit_us=100000)
            a = await self.byte()
            if a in ("S", "P"):
                ev = a
                continue
            if a >> 1 != self.address:
                ev = "P"
                continue
            await self.answer(0)
            self.low(self.sda, False)
            if a & 1:
                while True:
                    v = self.mem[self.ptr]
                    self.ptr = (self.ptr + 1) & 255
                    for i in range(8):
                        await self.answer((v >> (7 - i)) & 1)
                    self.low(self.sda, False)
                    if await self.bit() != 0:
                        break
                ev = "P"
            else:
                first = True
                while True:
                    ev = await self.byte()
                    if ev in ("S", "P"):
                        break
                    if first:
                        self.ptr = ev
                        first = False
                    else:
                        self.mem[self.ptr] = ev
                        self.ptr = (self.ptr + 1) & 255
                    await self.answer(0)
                    self.low(self.sda, False)


START, STOP, WRITE, READ_ACK, READ_NACK = 1, 2, 3, 4, 5


@cocotb.test()
async def i2c(dut):
    """I2C controller: write and read a memory, missing device, clock stretching."""
    c = await new_chip(dut)
    pg = c.pg
    dev = I2cMemory(c, 0x50, stretch_ps=2000 * NS)

    def setup():
        pg.load(4, program("i2c_host", PERIOD=40))
        pg.out("uio0", 4, 0, 2)
        pg.out("uio1", 4, 4, 2)
        pg.inp(4, 0, "uio0")
        pg.inp(4, 1, "uio1")
        pg.start(4)
    await c.call(setup)
    data = bytes(random.getrandbits(8) for _ in range(5))

    def steps():
        cmd = [START, WRITE, 0xA0, WRITE, 0x20]
        for b in data:
            cmd += [WRITE, b]
        pg.send(4, cmd + [STOP])
        assert pg.recv(4, 7) == bytes(7), "all acknowledged"
        pg.send(4, [START, WRITE, 0xA0, WRITE, 0x21, START, WRITE, 0xA1, READ_ACK, READ_ACK, READ_NACK, STOP])
        assert pg.recv(4, 6) == bytes(3) + data[1:4]
        pg.send(4, [START, WRITE, 0x42, STOP])
        assert pg.recv(4, 1) == b"\x01", "nobody at this address"
    await c.call(steps)
    assert bytes(dev.mem[0x20:0x25]) == data


@cocotb.test()
async def ws2812(dut):
    """LED strip: measure how long every pulse is high."""
    c = await new_chip(dut)
    pg = c.pg
    data = bytes(random.getrandbits(8) for _ in range(24))

    def setup():
        pg.out("uio6", 2, 0)
        pg.load(2, program("ws2812"))
        pg.start(2)
        pg.send(2, data)
    task = cocotb.start_soon(c.call(setup))
    await wait_level(c, "uio6", 0)                      # the lane takes over the wire
    bits, last_rise = [], None
    for _ in range(8 * len(data)):
        await wait_level(c, "uio6", 1)
        rise = get_sim_time("ns")
        if last_rise is not None and len(bits) % 8:
            assert abs(rise - last_rise - 1200) < 20, "one bit is 1.2 us"
        last_rise = rise
        await wait_level(c, "uio6", 0)
        high = get_sim_time("ns") - rise
        assert abs(high - 400) < 20 or abs(high - 800) < 20, "pulse of %d ns" % high
        bits.append(int(high > 600))
    await task
    assert bits == [b >> i & 1 for b in data for i in range(7, -1, -1)]
