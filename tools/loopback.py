"""The chip tests itself: lanes talk to each other over its own pins.

Works anywhere the host driver works (simulation, FPGA, Tiny Tapeout demo board). Wires needed
between the pins: uio0-uio1 and uio2-uio3, each with a pull-up resistor, and a pull-up on uio4.
"""
import random

from frames import can_frame, eth_frame

OD = 2                                     # open drain


def same(what, got, want):
    if got != want:
        raise AssertionError("%s: got %s, expected %s" % (what, bytes(got).hex(), bytes(want).hex()))


def rand(n):
    return bytes(random.getrandbits(8) for _ in range(n))


def setup_all(pg, program):
    """UART, SPI, I2C and CAN at the same time, both ends of each: all 8 lanes are busy."""
    names = ("uart_tx", "uart_rx", "spi_host", "spi_target", "i2c_host", "i2c_target", "can_tx", "can_rx")
    pg.stop(*range(8))
    for lane, name in enumerate(names):
        opts = {"spi_host": {"HALF": 12}, "uart_tx": {"PERIOD": 60, "FRAC": 0}, "uart_rx": {"PERIOD": 60, "FRAC": 0}, "i2c_host": {"PERIOD": 40}}.get(name, {})
        pg.load(lane, program(name, **opts))
    pg.out("uo2", 0, 0)
    pg.inp(1, 0, "uo2")
    pg.out("uio5", 2, 1)
    pg.out("uio6", 2, 4)
    pg.out("uio7", 2, 0)
    pg.out("uo3", 3, 0)
    pg.inp(2, 0, "uo3")
    pg.inp(3, 0, "uio5")
    pg.inp(3, 1, "uio6")
    pg.inp(3, 2, "uio7")
    pg.out("uio0", 4, 0, OD)
    pg.out("uio4", 4, 4, OD)
    pg.inp(4, 0, "uio0")
    pg.inp(4, 1, "uio4")
    pg.out("uio1", 5, 0, OD)
    pg.inp(5, 0, "uio1")
    pg.inp(5, 1, "uio4")
    pg.out("uio2", 6, 0, OD)
    pg.inp(6, 0, "uio2")
    pg.out("uio3", 7, 0, OD)
    pg.inp(7, 0, "uio3")
    pg.start(*range(8))


def round_all(pg):
    """One message over every protocol, all on the wires together. Returns the number of bytes."""
    uart, spi, back, i2c = rand(100), rand(30), rand(30), rand(8)
    ident, can, page = random.getrandbits(11), rand(random.randrange(9)), random.randrange(16) * 8
    steps = [1, 3, 0xA0, 3, page]
    for b in i2c:
        steps += [3, b]
    steps += [2, 1, 3, 0xA0, 3, page, 1, 3, 0xA1] + [4] * 7 + [5, 2]
    pg.send(3, back)
    pg.send(0, uart)
    pg.send(4, steps)
    pg.send(6, can_frame(ident, can))
    pg.send(2, bytes([30]) + spi)
    same("UART", pg.recv(1, 100), uart)
    same("SPI host received", pg.recv(2, 30), back)
    same("SPI target received", pg.recv(3, 30), spi)
    same("I2C", pg.recv(4, 10 + 3 + 8), bytes(13) + i2c)
    same("CAN acknowledge", pg.recv(6, 1), b"\0")
    same("CAN", pg.recv(7, 4 + len(can)), bytes([ident >> 3, (ident & 7) << 5 | len(can) >> 2, len(can)]) + can + b"\0")
    return 100 + 60 + 16 + len(can)


def setup_ethernet(pg, program):
    pg.stop(*range(8))
    pg.load(0, program("eth_tx"))
    pg.load(1, program("eth_rx"))
    pg.out("uo2", 0, 0)
    pg.out("uo3", 0, 1)
    pg.inp(1, 0, "uo2")
    pg.start(0)
    pg.start(1)


def round_ethernet(pg, size=64):
    """One 10 Mbit/s frame from lane 0 to lane 1. The whole frame must fit in the receive queue."""
    frame = eth_frame(rand(6), rand(6), 0x88B5, rand(size))
    pg.send(0, frame)
    pg.signal(0)
    got = pg.recv(1, len(frame) - 2 + 5)
    same("Ethernet", got[:-5], frame[2:])
    same("Ethernet status", got[-1:], b"\0")
    return len(frame) - 2


def setup_bridge(pg, program):
    """UART at 1 Mbaud in, UART at 3 Mbaud out; lane 2 takes its bytes straight from lane 1."""
    pg.stop(*range(8))
    for lane, name, period in ((0, "uart_tx", 60), (1, "uart_rx", 60), (2, "uart_tx", 20), (3, "uart_rx", 20)):
        pg.load(lane, program(name, PERIOD=period, FRAC=0))
    pg.out("uo2", 0, 0)
    pg.inp(1, 0, "uo2")
    pg.bridge(2, 1)
    pg.out("uo3", 2, 0)
    pg.inp(3, 0, "uo3")
    pg.start(0, 1, 2, 3)


def round_bridge(pg):
    data = rand(120)
    pg.send(0, data)
    same("bridge", pg.recv(3, 120), data)
    return 120
