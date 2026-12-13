"""Ethernet, CAN, USB and the target roles, against models of the other side of the cable."""
import random
import zlib

import cocotb
from cocotb.triggers import Timer

from common import NS, new_chip, program
from frames import can_frame, eth_frame
from usb_keyboard import Keyboard
from test_protocols import wait_level

PS = 1


# ---- Ethernet --------------------------------------------------------------------------------
def eth_bits(frame):
    data = bytes([0x55] * 7 + [0xD5]) + frame + zlib.crc32(frame).to_bytes(4, "little")
    return [(b >> i) & 1 for b in data for i in range(8)]


async def eth_listen(chip, plus, minus):
    """Decode one Manchester frame from its edges; returns the frame after checking the CRC."""
    await wait_level(chip, plus, 0)                     # a lane that is not running yet shows 1
    while chip.level(plus) == 0:
        await Timer(2000, "ps")
    # the first bit is a 1: the line goes 0 -> 1 in its middle
    bits = []
    while True:
        await Timer(75000, "ps")                        # 3/4 bit after the middle: next first half
        a, d = chip.level(plus), chip.level(minus)
        assert a != d, "bit %d: the pair must be differential during the frame" % len(bits)
        for _ in range(60):                             # edge in the middle of the bit
            if chip.level(plus) != a:
                break
            await Timer(1000, "ps")
        else:
            break                                       # no edge: end pulse
        bits.append(1 - a)
    while chip.level(plus):
        await Timer(5000, "ps")
    assert chip.level(minus) == 0
    text = "".join(str(b) for b in [1] + bits)
    i = text.index("1010101011") + 10
    assert i == 64, "preamble and start delimiter are 64 bits"
    body = [int(x) for x in text[i:]]
    assert len(body) % 8 == 0
    data = bytes(sum(body[k + j] << j for j in range(8)) for k in range(0, len(body), 8))
    assert zlib.crc32(data[:-4]).to_bytes(4, "little") == data[-4:], "CRC"
    return data[:-4]


async def eth_talk(chip, pin, frame, half_ps=50000, jitter_ps=0, bad=False):
    bits = eth_bits(frame)
    if bad:
        bits[200] ^= 1
    for b in bits:
        for level in (1 - b, b):
            chip.drive(pin, level)
            await Timer(half_ps + random.randint(-jitter_ps, jitter_ps), "ps")
    chip.drive(pin, 1)
    await Timer(300 * NS, "ps")
    chip.drive(pin, 0)


@cocotb.test()
async def ethernet_tx(dut):
    """10BASE-T transmitter: two frames, preamble, CRC-32, end pulse."""
    c = await new_chip(dut)
    pg = c.pg

    def setup():
        pg.out("uo2", 0, 0)
        pg.out("uo3", 0, 1)
        pg.load(0, program("eth_tx"))
        pg.start(0)
    await c.call(setup)
    for n in (46, 70):
        payload = bytes(random.getrandbits(8) for _ in range(n))
        want = eth_frame(b"\xff" * 6, b"\x02\0\0\0\0\x01", 0x88B5, payload)
        dev = cocotb.start_soon(eth_listen(c, "uo2", "uo3"))
        await c.call(pg.send, 0, want)
        await c.call(pg.signal, 0)
        assert await dev == want[2:]
    assert await c.call(pg.reg, 6) == 0, "a deadline was missed"


@cocotb.test()
async def ethernet_rx(dut):
    """10BASE-T receiver: exact clock, +-0.5% clock with 4 ns jitter, and a broken frame."""
    c = await new_chip(dut)
    pg = c.pg
    c.drive("ui3", 0)

    def setup():
        pg.inp(1, 0, "ui3")
        pg.load(1, program("eth_rx"))
        pg.reg(4, 0xFF)
        pg.start(1)
    await c.call(setup)
    await Timer(1000 * NS, "ps")
    for half, jitter, bad in ((50000, 0, 0), (50250, 4000, 0), (49750, 4000, 0), (50000, 0, 1), (50000, 0, 0)):
        frame = bytes(random.getrandbits(8) for _ in range(64))
        await eth_talk(c, "ui3", frame, half, jitter, bad)
        await Timer(3000 * NS, "ps")
        assert c.level("uo1") == 1, "interrupt after a frame"
        got = await c.call(pg.recv, 1)
        if bad:
            assert got[-1] == 1, "the broken CRC must be noticed"
        else:
            assert got == frame + zlib.crc32(frame).to_bytes(4, "little") + b"\0"
        await c.call(pg.reg, 3, 0xFF)


# ---- CAN -------------------------------------------------------------------------------------
def can_crc(bits):
    """CRC-15 of CAN, written the other way round than in the chip (shift left, 0x4599)."""
    crc = 0
    for b in bits:
        x = b ^ (crc >> 14 & 1)
        crc = crc << 1 & 0x7FFF
        if x:
            crc ^= 0x4599
    return [(crc >> i) & 1 for i in range(14, -1, -1)]


def can_stuff(bits):
    out = []
    run, last = 0, None
    for b in bits:
        run = run + 1 if b == last else 1
        last = b
        out.append(b)
        if run == 5:
            out.append(1 - b)
            run, last = 1, 1 - b
    return out


def can_bits(ident, data):
    b = [0] + [(ident >> i) & 1 for i in range(10, -1, -1)] + [0, 0, 0]
    b += [(len(data) >> i) & 1 for i in (3, 2, 1, 0)]
    for x in data:
        b += [(x >> i) & 1 for i in range(7, -1, -1)]
    return b


class CanBus:
    """One open-drain wire (uio4): 0 wins. The chip and the model both hang on it."""
    BIT = 2000 * NS

    def __init__(self, chip):
        self.c = chip

    def put(self, v):
        self.c.drive("uio4", 0 if v == 0 else None)

    async def send(self, ident, data, corrupt=False):
        bits = can_bits(ident, data)
        bits = can_stuff(bits + can_crc(bits))
        if corrupt:
            bits[30] ^= 1
        for b in bits + [1]:
            self.put(b)
            await Timer(self.BIT, "ps")
        self.put(1)
        await Timer(self.BIT // 2, "ps")
        ack = self.c.level("uio4")
        await Timer(self.BIT // 2, "ps")
        await Timer(8 * self.BIT, "ps")
        return ack == 0

    async def receive(self, ack=True):
        await wait_level(self.c, "uio4", 0)
        await Timer(self.BIT // 2, "ps")
        raw, bits, run, last = [], [], 0, None
        need = 19
        while True:
            b = self.c.level("uio4")
            if run == 5:
                assert b == 1 - last, "stuffing error"
                run, last = 1, b
            else:
                bits.append(b)
                run = run + 1 if b == last else 1
                last = b
            if len(bits) == 19:
                n = int("".join(map(str, bits[15:19])), 2)
                need = 19 + 8 * n + 15
            await Timer(self.BIT, "ps")
            if len(bits) == need and need > 19 - 1 and run != 5:
                break
        assert self.c.level("uio4") == 1, "CRC delimiter"
        assert can_crc(bits[:-15]) == bits[-15:], "CRC"
        await Timer(self.BIT // 2, "ps")
        if ack:
            self.put(0)
        await Timer(self.BIT, "ps")
        self.put(1)
        for _ in range(8):
            await Timer(self.BIT, "ps")
            assert self.c.level("uio4") == 1, "end of frame"
        ident = int("".join(map(str, bits[1:12])), 2)
        return ident, bytes(int("".join(map(str, bits[19 + 8 * i:27 + 8 * i])), 2) for i in range((len(bits) - 34) // 8))


@cocotb.test()
async def can_bus(dut):
    """CAN at 500 kbit/s: send, missing acknowledge, lost arbitration, receive, bad CRC."""
    c = await new_chip(dut)
    pg = c.pg
    bus = CanBus(c)

    def setup():
        pg.out("uio4", 5, 0, 2)
        pg.inp(5, 0, "uio4")
        pg.load(5, program("can_tx"))
        pg.start(5)
    await c.call(setup)
    for ident, data, ack in ((0x123, b"\x00\x00\xff\xff\x55", True), (0x7FF, b"", True), (0x000, bytes(8), False)):
        dev = cocotb.start_soon(bus.receive(ack))
        await c.call(pg.send, 5, can_frame(ident, data))
        assert await dev == (ident, data)
        assert await c.call(pg.recv, 5, 1) == (b"\0" if ack else b"\2")

    # both start together: the lower identifier wins and its message is not disturbed
    await c.call(pg.send, 5, can_frame(0x321, b"lost"))
    await wait_level(c, "uio4", 0)
    await bus.send(0x301, b"won")
    assert await c.call(pg.recv, 5, 1) == b"\1"

    def receiver():
        pg.stop(5)
        pg.out("uio4", 6, 0, 2)
        pg.inp(6, 0, "uio4")
        pg.load(6, program("can_rx"))
        pg.start(6)
    await c.call(receiver)
    await Timer(30000 * NS, "ps")
    for ident, data, bad in ((0x0F0, b"\xff\xff\xff\x00", 0), (0x555, b"", 0), (0x2AA, b"broken", 1), (0x7F, bytes(8), 0)):
        acked = await bus.send(ident, data, bad)
        got = await c.call(pg.recv, 6)
        await Timer(20000 * NS, "ps")
        if bad:
            assert got[-1] == 1 and not acked
        else:
            assert got == bytes([ident >> 3, (ident & 7) << 5 | len(data) >> 2, len(data)]) + data + b"\0"
            assert acked


# ---- target roles ----------------------------------------------------------------------------
@cocotb.test()
async def spi_target(dut):
    """The chip as SPI device, mode 0, SCK = 3 MHz."""
    c = await new_chip(dut)
    pg = c.pg
    answers = bytes(random.getrandbits(8) for _ in range(6))
    c.drive("ui4", 0)

    def setup():
        pg.inp(3, 0, "ui3")
        pg.inp(3, 1, "ui4")
        pg.inp(3, 2, "ui5")
        pg.out("uio7", 3, 0)
        pg.load(3, program("spi_target"))
        pg.send(3, answers)
        pg.start(3)
    await c.call(setup)
    await Timer(1000 * NS, "ps")
    half = 166 * NS
    for part, back in ((4, answers[:4]), (4, answers[4:] + b"\xff\xff")):
        out = bytes(random.getrandbits(8) for _ in range(part))
        c.drive("ui3", 0)
        await Timer(500 * NS, "ps")
        got = []
        for byte in out:
            v = 0
            for i in range(8):
                c.drive("ui5", (byte >> (7 - i)) & 1)
                await Timer(half, "ps")
                v = v << 1 | c.level("uio7")
                c.drive("ui4", 1)
                await Timer(half, "ps")
                c.drive("ui4", 0)
            got.append(v)
        await Timer(half, "ps")
        c.drive("ui3", 1)
        await Timer(500 * NS, "ps")
        assert bytes(got) == back
        assert await c.call(pg.recv, 3) == out


@cocotb.test()
async def i2c_chip_to_chip(dut):
    """Two lanes talk to each other: i2c_host writes and reads the memory that i2c_target plays."""
    c = await new_chip(dut)
    pg = c.pg
    data = bytes(random.getrandbits(8) for _ in range(4))

    def steps():
        for lane, prog in ((4, program("i2c_host", PERIOD=40)), (7, program("i2c_target"))):
            pg.load(lane, prog)
            pg.out("uio0" if lane == 4 else "uio2", lane, 0, 2)
            pg.inp(lane, 0, "uio0" if lane == 4 else "uio2")
            pg.inp(lane, 1, "uio1")
        pg.out("uio1", 4, 4, 2)
        pg.start(4, 7)
    await c.call(steps)

    async def wire():                                   # uio0 and uio2 are one wire (SDA)
        while True:
            a = int(dut.uio_oe.value[0])
            b = int(dut.uio_oe.value[2])
            c.drive("uio2", 0 if a else None)
            c.drive("uio0", 0 if b else None)
            await Timer(4000, "ps")
    cocotb.start_soon(wire())

    def talk():
        pg.mem_write(0x480, b"\xA5")
        cmd = [1, 3, 0xA0, 3, 0x7E]
        for b in data:
            cmd += [3, b]
        pg.send(4, cmd + [2])
        assert pg.recv(4, 6) == bytes(6)
        assert pg.mem_read(0x47E, 4) == data, "the host sees what was written over I2C"
        pg.mem_write(0x47F, b"\x3C")
        pg.send(4, [1, 3, 0xA0, 3, 0x7E, 1, 3, 0xA1, 4, 4, 5, 2])
        assert pg.recv(4, 6) == bytes(3) + bytes([data[0], 0x3C, data[2]])
        pg.send(4, [1, 3, 0xA4, 2])
        assert pg.recv(4, 1) == b"\1"
    await c.call(talk)


# ---- USB -------------------------------------------------------------------------------------
class UsbHost:
    """A USB host port with one low-speed device. Bit-level model of the host side."""
    BIT = 666667

    def __init__(self, chip, dplus, dminus):
        self.c, self.dp, self.dm = chip, dplus, dminus
        chip.dut.ext_pull.value = 0xFF & ~(1 << int(dplus[3:]))
        self.pull()

    def pull(self):
        """Nobody drives: resistors pull D+ down and D- up, the idle level J."""
        self.c.drive(self.dp, None)
        self.c.drive(self.dm, None)

    def line(self, p, m):
        self.c.drive(self.dp, p)
        self.c.drive(self.dm, m)

    async def wait(self, bits):
        await Timer(round(bits * self.BIT), "ps")

    @staticmethod
    def crc(data_bits, width, poly):
        """CRC of USB (shift left), returned as bits in sending order."""
        r = (1 << width) - 1
        for b in data_bits:
            top = r >> (width - 1) & 1
            r = r << 1 & ((1 << width) - 1)
            if top ^ b:
                r ^= poly
        r ^= (1 << width) - 1
        return [(r >> (width - 1 - i)) & 1 for i in range(width)]

    @staticmethod
    def bits(data):
        return [(b >> i) & 1 for b in data for i in range(8)]

    async def send(self, pid, payload_bits=()):
        seq = [0] * 7 + [1] + self.bits([pid]) + list(payload_bits)
        level, ones = 0, 0
        for b in seq:
            ones = ones + 1 if b else 0
            level = level if b else 1 - level
            self.line(level, 1 - level)
            await self.wait(1)
            if ones == 6:
                level, ones = 1 - level, 0
                self.line(level, 1 - level)
                await self.wait(1)
        self.line(0, 0)
        await self.wait(2)
        self.line(0, 1)
        await self.wait(1)

    async def token(self, pid, addr, ep):
        b = [(addr >> i) & 1 for i in range(7)] + [(ep >> i) & 1 for i in range(4)]
        await self.send(pid, b + self.crc(b, 5, 0x05))

    async def data(self, pid, data, broken=False):
        b = self.bits(data)
        c = self.crc(b, 16, 0x8005)
        if broken:
            c[3] ^= 1
        await self.send(pid, b + c)

    def chip_drives(self):
        n = int(self.dp[3:])
        return int(self.c.dut.uio_oe.value[n]) == 1

    async def receive(self):
        """Listen for a packet of the device: (pid, data) or None after 16 bit times."""
        t = 0
        while not self.chip_drives():
            await Timer(20000, "ps")
            t += 20000
            if t > 16 * self.BIT:
                return None
        self.pull()
        while self.c.level(self.dp) == 0:
            await Timer(5000, "ps")
        await self.wait(0.5)
        prev, ones, bits = 0, 0, []
        while True:
            p, m = self.c.level(self.dp), self.c.level(self.dm)
            if p == 0 and m == 0:
                break
            assert p != m
            b = int(p == prev)
            prev = p
            if ones == 6:
                assert b == 0, "bit stuffing"
                ones = 0
            else:
                bits.append(b)
                ones = ones + 1 if b else 0
            await self.wait(1)
        await self.wait(1)
        assert (self.c.level(self.dp), self.c.level(self.dm)) == (0, 0), "end of packet is 2 bits long"
        await self.wait(1)
        assert (self.c.level(self.dp), self.c.level(self.dm)) == (0, 1), "then one bit J"
        while self.chip_drives():
            await Timer(20000, "ps")
        self.line(0, 1)
        assert bits[:8] == [0] * 7 + [1] and len(bits) % 8 == 0
        raw = [sum(bits[8 * k + i] << i for i in range(8)) for k in range(1, len(bits) // 8)]
        assert raw[0] >> 4 == (~raw[0] & 15), "PID check bits"
        if raw[0] & 3 == 3:
            body = bits[16:-16]
            assert self.crc(body, 16, 0x8005) == bits[-16:], "CRC-16"
            return raw[0], bytes(raw[1:-2])
        return raw[0], b""

    # ---- transactions --------------------------------------------------------------------
    async def get_packet(self, addr, ep, tries=200, ack=True):
        for _ in range(tries):
            await self.token(0x69, addr, ep)
            r = await self.receive()
            if r is None:
                return None
            if r[0] != 0x5A:
                if ack:
                    await self.wait(2)
                    await self.send(0xD2)
                await self.wait(4)
                return r
            await self.wait(60)
        return "NAK"

    async def control_read(self, addr, request, length):
        await self.token(0x2D, addr, 0)
        await self.wait(2)
        await self.data(0xC3, request)
        assert await self.receive() == (0xD2, b""), "SETUP must be acknowledged"
        out, pid = b"", 0x4B
        while len(out) < length:
            r = await self.get_packet(addr, 0)
            assert r[0] == pid, "data toggle"
            pid ^= 0x88
            out += r[1]
            if len(r[1]) < 8:
                break
        await self.token(0xE1, addr, 0)
        await self.wait(2)
        await self.data(0x4B, b"")
        assert await self.receive() == (0xD2, b"")
        await self.wait(4)
        return out

    async def control_write(self, addr, request):
        await self.token(0x2D, addr, 0)
        await self.wait(2)
        await self.data(0xC3, request)
        assert await self.receive() == (0xD2, b"")
        assert await self.get_packet(addr, 0) == (0x4B, b"")


@cocotb.test()
async def usb_keyboard(dut):
    """USB low speed: a host resets, enumerates and reads a keyboard that the chip plays."""
    c = await new_chip(dut)
    pg = c.pg
    host = UsbHost(c, "uio5", "uio6")
    host.line(0, 1)

    def setup():
        pg.out("uio5", 2, 0)
        pg.out("uio6", 2, 1)
        pg.inp(2, 0, "uio5")
        pg.inp(2, 1, "uio6")
        pg.load(2, program("usb_device"))
        pg.start(2)
        return Keyboard(pg, 2)
    kb = await c.call(setup)

    async def computer():
        while True:
            await c.call(kb.poll)
            await Timer(1000 * NS, "ps")
    cocotb.start_soon(computer())

    host.line(0, 0)
    await host.wait(40)
    host.line(0, 1)
    await host.wait(30)
    d = await host.control_read(0, bytes([0x80, 6, 0, 1, 0, 0, 18, 0]), 18)
    assert len(d) == 18 and d[:4] == bytes([18, 1, 0x10, 1]) and d[7] == 8
    await host.control_write(0, bytes([0, 5, 23, 0, 0, 0, 0, 0]))           # address 23
    await host.wait(100)
    assert await host.get_packet(0, 0, tries=1) is None, "address 0 must be silent now"
    await host.wait(10)
    cfg = await host.control_read(23, bytes([0x80, 6, 0, 2, 0, 0, 34, 0]), 34)
    assert len(cfg) == 34 and cfg[2] == 34 and cfg[27:30] == b"\x07\x05\x81"
    rep = await host.control_read(23, bytes([0x81, 6, 0, 0x22, 0, 0, 45, 0]), 45)
    assert len(rep) == 45 and rep[-1] == 0xC0
    await host.control_write(23, bytes([0, 9, 1, 0, 0, 0, 0, 0]))           # configuration 1

    # a broken packet gets no answer
    await host.token(0x2D, 23, 0)
    await host.wait(2)
    await host.data(0xC3, bytes(8), broken=True)
    assert await host.receive() is None
    await host.wait(10)

    kb.type_keys([0x0B, 0x0C])                                              # "h", "i"
    keys = []
    lost = await host.get_packet(23, 1, ack=False)                          # no ACK: sent again
    for _ in range(4):
        keys.append(await host.get_packet(23, 1))
    assert lost == keys[0]
    assert [k[0] for k in keys] == [0xC3, 0x4B, 0xC3, 0x4B]
    assert [k[1][2] for k in keys] == [0x0B, 0, 0x0C, 0]
