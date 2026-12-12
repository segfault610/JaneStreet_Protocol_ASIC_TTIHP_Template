"""Polyglot host driver: loads programs and moves bytes over the SPI host port.

The only thing it needs is xfer(bytes) -> bytes: one SPI transfer, mode 0, CS low for the whole
transfer. The same file is used by the simulation (tb/system), on the FPGA board and on the Tiny
Tapeout demo board (MicroPython), where xfer is three lines around machine.SPI.
"""

# register addresses (space 0), see docs/blocks/host.md
ID, LANES, RUN, IRQ, IRQ_MASK, HALTED, MISSED, ILLEGAL = range(8)
RX_READY, TX_EMPTY, EVENT = 8, 9, 10
OUT_CFG, IN_CFG, ROUTE, PC = 0x10, 0x20, 0x40, 0x48

# output modes
OFF, NORMAL, OPEN_DRAIN, INVERTED = range(4)
CK = 4                                    # lane pin number of the clock pin

# chip pin names -> number in the output map / input map
OUT_PINS = dict([("uio%d" % i, i) for i in range(8)] + [("uo%d" % i, 6 + i) for i in range(2, 8)])
IN_PINS = dict([("uio%d" % i, i) for i in range(8)] + [("ui%d" % i, 5 + i) for i in range(3, 8)] +
               [("uo2", 13), ("uo3", 14), ("one", 15)])

REG, PROG, QUEUE, MEM = range(4)


class Polyglot:
    def __init__(self, xfer, queue_size=128):
        self.xfer = xfer
        self.queue_size = queue_size
        self.run_mask = 0
        self.in_map = {}

    # ---- transfers -----------------------------------------------------------------------
    def write(self, space, part, addr, data):
        self.xfer(bytes([0x80 | space << 4 | part, addr]) + bytes(data))

    def read(self, space, part, addr, count):
        """Return (filler byte, data)."""
        r = self.xfer(bytes([space << 4 | part, addr, 0]) + bytes(count))
        return r[2], r[3:]

    def reg(self, addr, value=None):
        if value is None:
            return self.read(REG, 0, addr, 1)[1][0]
        self.write(REG, 0, addr, [value])

    # ---- set-up --------------------------------------------------------------------------
    def load(self, lane, words):
        """Stop the lane, empty its queues and write its program."""
        self.stop(lane)
        self.reg(ILLEGAL, 1 << lane)                       # writing this register empties queues
        data = b"".join(bytes([w >> 8, w & 255]) for w in words)
        self.write(PROG, lane, 0, data)

    def read_program(self, lane, count):
        d = self.read(PROG, lane, 0, 2 * count)[1]
        return [d[2 * i] << 8 | d[2 * i + 1] for i in range(count)]

    def start(self, *lanes):
        """Start lanes; all of them begin in the same clock cycle."""
        for n in lanes:
            self.run_mask |= 1 << n
        self.reg(RUN, self.run_mask)

    def stop(self, *lanes):
        for n in lanes:
            self.run_mask &= ~(1 << n)
        self.reg(RUN, self.run_mask)

    def out(self, pin, lane, lane_pin, mode=NORMAL):
        """Connect chip pin 'uo3' or 'uio0' to lane pin 0-3 (P0-P3) or CK."""
        self.reg(OUT_CFG + OUT_PINS[pin], mode << 6 | lane << 3 | lane_pin)

    def inp(self, lane, lane_input, pin):
        """Let lane input 0-3 (I0-I3) listen to a chip pin."""
        m = self.in_map.setdefault(lane, 0xFFFF)
        m = m & ~(15 << 4 * lane_input) | IN_PINS[pin] << 4 * lane_input
        self.in_map[lane] = m
        self.write(REG, 0, IN_CFG + 2 * lane, [m & 255, m >> 8])

    def bridge(self, lane, source=None):
        """Let 'lane' pull from the receive queue of lane 'source' (None: from the host again)."""
        self.reg(ROUTE + lane, 0 if source is None else 8 | source)

    # ---- data ----------------------------------------------------------------------------
    def tx_level(self, lane):
        return self.read(QUEUE, 8 | lane, 0, 0)[0]

    def rx_level(self, lane):
        return self.read(QUEUE, lane, 0, 0)[0]

    def send(self, lane, data):
        """Queue bytes for a lane; waits while the queue is full."""
        data = bytes(data)
        while data:
            room = self.queue_size - self.tx_level(lane)
            if room > 0:
                self.write(QUEUE, lane, 0, data[:room])
                data = data[room:]

    def recv(self, lane, count=None, tries=1000):
        """Return what the lane received. With count: wait until that many bytes are there."""
        out = b""
        while True:
            n = self.rx_level(lane)
            if count is not None:
                n = min(n, count - len(out))
            if n:
                out += bytes(self.read(QUEUE, lane, 0, n)[1])
            if count is None or len(out) == count:
                return out
            tries -= 1
            if tries == 0:
                raise RuntimeError("lane %d: got %d of %d bytes: %s" % (lane, len(out), count, out))

    def signal(self, flag):
        """Set event flag 0-3: wakes a lane that waits with 'wait event, flag'."""
        self.reg(EVENT, 1 << flag)

    def mem_write(self, addr, data):
        self.write(MEM, addr >> 8, addr & 255, data)

    def mem_read(self, addr, count):
        return bytes(self.read(MEM, addr >> 8, addr & 255, count)[1])
