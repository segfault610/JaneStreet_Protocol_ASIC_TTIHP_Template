"""Reference model of one Polyglot lane, written from docs/isa.md (not from the RTL).

step() is one clock cycle. tb/lane runs random programs on this model and on the RTL at the same
time and compares them in every cycle.
"""

M16 = 0xFFFF


class Lane:
    def __init__(self, program):
        self.prog = list(program) + [0] * (256 - len(program))
        self.r = [0, 0, 0, 0]
        self.pc = 0
        self.started = False
        self.halted = self.illegal = self.missed = False
        self.link = 0
        self.z = self.c = self.f = False
        self.out = 0                       # bit 0-3 P0-P3, bit 4 CK
        self.dir = 0
        self.period = self.phase = self.frac = 0
        self.bits = self.edge = self.poly = 0
        self.count = 0                     # timebase: cycles to the next tick
        self.frac_sum = 0
        self.extra = False
        self.edge_used = False
        self.tsr = self.rsr = self.crc = 0
        self.run = 0
        self.last = 0
        self.prev_level = 1
        self.stuff_err = False
        self.n = 0                         # bits already done by the present OUT / IN
        self.old_pins = 0xF
        self.quiet = 0
        self.armed = False

    # ---- helpers -------------------------------------------------------------------------
    def stuff_due(self):
        return (self.bits & 7) != 0 and self.run == (self.bits & 7)

    def stuff_value(self):
        return (1 - self.last) if self.bits & 8 else 0

    def count_run(self, bit):
        if self.bits & 8:                  # count equal bits
            self.run = min(self.run + 1, 7) if self.run and bit == self.last else 1
        else:                              # count ones
            self.run = min(self.run + 1, 7) if bit else 0
        self.last = bit

    def crc_bit(self, bit):
        fb = (self.crc ^ bit) & 1
        self.crc = (self.crc >> 1) ^ (self.poly if fb else 0)

    def put_pin(self, n, v):
        self.out = self.out & ~(1 << n) | v << n

    def clock_pin(self, side):
        if side == 1:
            self.out ^= 16
        elif side == 2:
            self.out &= ~16
        elif side == 3:
            self.out |= 16

    # ---- one clock cycle -----------------------------------------------------------------
    def step(self, pins, txq=None, txq_empty=True, rx_ready=True, evt=0, mem_ack=False, mem_data=0):
        """pins: I3..I0. txq: byte offered by the transmit queue or None.
        Returns a dict of what the lane does towards the outside in this cycle."""
        act = {"pop": False, "push": None, "irq": False, "set": 0, "clr": 0, "mem": None}
        tick = self.count <= 1
        edge = (pins ^ self.old_pins) & 1
        per, pha, fra, edg = self.period, self.phase, self.frac, self.edge
        sync = None
        used = False                       # the tick was used by an @t instruction
        idle = False
        clear_flags = False

        if self.halted:
            idle = True
            running = False
        elif not self.started:
            self.started = True            # first cycle: the program memory is read
            running = False
        else:
            running = True
            w = self.prog[self.pc]
            op, t, side, arg = w >> 12, w >> 11 & 1, w >> 9 & 3, w & 511
            go = not t or tick
            nxt = (self.pc + 1) & 255
            done = True

            if op == 0:
                used = t and tick
                sub = arg >> 5
                if sub == 3:
                    idle = go
                if go:
                    if sub == 1:
                        self.halted = True
                    elif sub == 2:
                        nxt = self.link
                    elif sub == 3:
                        sync = per if arg & 1 else pha
                    elif sub == 4:
                        act["irq"] = True
                    elif sub == 5:
                        act["set"] = arg & 15
                    elif sub == 6:
                        if arg & 2:
                            self.crc = (1 << self.poly.bit_length()) - 1
                        if arg & 1:
                            self.crc = 0
                        if arg & 4:
                            self.run = self.last = 0
                            self.prev_level = pins & 1
                        clear_flags = bool(arg & 8)
                    elif sub == 7:
                        ck = self.out & 16
                        self.out ^= arg & 31
                        if side:           # "side" wins over "tog ck"
                            self.out = self.out & 15 | ck
                    self.clock_pin(side)
                done = go
            elif op == 1:
                used = t and tick
                if go:
                    m, v = arg >> 4 & 15, arg & 15
                    if arg & 256:
                        self.dir = self.dir & ~m | v & m
                    else:
                        self.out = self.out & ~m | v & m
                    self.clock_pin(side)
                done = go
            elif op in (2, 3):
                used = t and tick
                n, raw, inv, quad, sel = arg >> 5, arg >> 4 & 1, arg >> 3 & 1, arg >> 2 & 1, arg & 3
                due = self.stuff_due()
                if n == 0 and not due:
                    done = True
                elif not go:
                    done = False
                else:
                    stuffed = due and (n == 0 or not raw)
                    if op == 2:
                        self.send(stuffed, raw, inv, quad, sel)
                    else:
                        self.receive(stuffed, raw, inv, quad, pins, sel)
                    self.clock_pin(side)
                    if n == 0:
                        done = True
                    else:
                        if not stuffed:
                            self.n = (self.n + 1) & 15
                        done = not stuffed and self.n == n
                if done:
                    self.n = 0
            elif op == 4:
                used = t and tick
                kind, idx = arg >> 6, arg >> 4 & 3
                a, b = pins >> idx & 1, self.old_pins >> idx & 1
                hit = [not a, a, a and not b, b and not a, a != b, evt >> idx & 1, True, True][kind]
                done = bool(go and hit)
                if done:
                    self.f = False
                    if arg & 8:
                        sync = pha
                    if kind == 5:
                        act["clr"] = 1 << idx
                elif arg & 4 and tick:
                    if self.r[3] == 0:
                        self.f = True
                        done = True
                    else:
                        self.r[3] -= 1
                if done:
                    self.clock_pin(side)
                else:
                    idle = True
            elif op == 5:
                i0, i1 = pins & 1, pins >> 1 & 1
                cond = [True, self.z, not self.z, self.c, not self.c, i0, not i0, i1, not i1, self.f,
                        txq_empty, not rx_ready, self.quiet >= (self.edge >> 2 & 15), self.stuff_err,
                        i0 != (self.out & 1), self.missed][w >> 8 & 15]
                if cond:
                    nxt = w & 255
            elif op == 6:
                i = w >> 8 & 3
                self.r[i] = (self.r[i] - 1) & M16
                if self.r[i]:
                    nxt = w & 255
                self.clock_pin(w >> 10 & 3)
            elif op == 7:
                self.link = nxt
                nxt = w & 255
            elif op in (8, 9):
                self.immediate(op, w >> 10 & 3, w >> 8 & 3, w & 255)
            elif op == 10:
                used = t and tick
                if go:
                    self.alu(arg >> 6, arg >> 4 & 3, arg & 15, pins)
                    self.clock_pin(side)
                done = go
            elif op == 11:
                used = t and tick
                if go:
                    v = self.r[arg & 3]
                    d = arg >> 4 & 15
                    if d == 0:
                        self.tsr = v & 255
                    elif d == 1:
                        self.crc = self.crc & 0xFFFF0000 | v
                    elif d == 2:
                        self.crc = self.crc & 0xFFFF | v << 16
                    elif d == 3:
                        self.period = v
                    elif d == 4:
                        self.phase = v
                    elif d == 5:
                        self.out = self.out & 16 | v & 15
                    elif d == 6:
                        self.dir = v & 15
                    self.clock_pin(side)
                done = go
            elif op == 12:
                push = arg >> 8
                ok = rx_ready if push else txq is not None
                used = t and tick and ok
                if not push and txq is None and not arg & 128:
                    idle = True
                done = go and ok
                if done:
                    if push:
                        v = self.rsr if arg & 4 else self.r[arg & 3]
                        act["push"] = v >> 8 if arg & 64 else v & 255
                    else:
                        act["pop"] = True
                        i = arg & 3
                        if arg & 4:
                            self.tsr = txq
                        elif arg & 64:
                            self.r[i] = self.r[i] & 255 | txq << 8
                        else:
                            self.r[i] = txq
                    self.clock_pin(side)
            elif op == 13:
                self.configure(w >> 8 & 15, w & 255)
            elif op == 14:
                i = arg >> 4 & 3
                v = self.rsr if arg & 4 else self.r[arg & 3]
                act["mem"] = (arg >> 8, self.r[i] & 0xFFF, v & 255)
                done = mem_ack
                if done:
                    if arg & 128:
                        self.r[i] = (self.r[i] + 1) & M16
                    if not arg & 256:
                        if arg & 4:
                            self.tsr = mem_data
                        else:
                            self.r[arg & 3] = mem_data
            else:
                self.halted = self.illegal = True

        # ---- timebase, with the settings from before this instruction ----
        hit = edge and (edg >> (0 if pins & 1 else 1) & 1) and not self.edge_used
        if sync is not None and op == 0 and arg & 1 and not hit:
            self.count, self.extra = per, False
        elif sync is not None or hit:
            self.count, self.extra = pha, False
        elif tick:
            self.count = per
            s = self.frac_sum + fra
            self.extra, self.frac_sum = s > 255, s & 255
        elif self.extra:
            self.extra = False
        else:
            self.count -= 1
        if hit:
            self.edge_used = True
        elif tick:
            self.edge_used = False

        # ---- deadline check ----
        late = running and tick and self.armed and not used and not idle
        if clear_flags:
            self.missed = self.stuff_err = self.f = False
        elif late:
            self.missed = True
        if idle:
            self.armed = False
        elif used:
            self.armed = True

        # ---- line watching ----
        if edge:
            self.quiet = 0
        elif tick:
            self.quiet = min(self.quiet + 1, 15)
        self.old_pins = pins

        if running and done and not self.halted:
            self.pc = nxt
        return act

    # ---- pieces of instructions ----------------------------------------------------------
    def send(self, stuffed, raw, inv, quad, sel):
        msb = self.bits & 32
        if quad:
            nib = [(self.tsr >> 4) if msb else self.tsr & 15, self.crc & 15, 0, 15][sel] ^ (15 if inv else 0)
            self.out = self.out & 16 | nib
            if not stuffed:
                if sel == 0:
                    self.tsr = (self.tsr << 4) & 255 if msb else self.tsr >> 4
                elif sel == 1:
                    self.crc >>= 4
            return
        if stuffed:
            bit = self.stuff_value()
        else:
            d = [(self.tsr >> 7 if msb else self.tsr & 1), self.crc & 1, 0, 1][sel]
            if sel == 0:
                self.tsr = (self.tsr << 1) & 255 if msb else self.tsr >> 1
            if sel == 1:
                self.crc >>= 1
            elif not raw:
                self.crc_bit(d)
            bit = d ^ inv
        if not raw:
            self.count_run(bit)
        level = (bit ^ 1 ^ (self.out & 1)) if self.bits & 16 else bit
        self.put_pin(0, level)
        if self.bits & 64:
            self.put_pin(1, 1 - level)

    def receive(self, stuffed, raw, inv, quad, pins, sel):
        msb = self.bits & 32
        level = (pins >> sel & 1) ^ inv
        bit = int(level == self.prev_level) if self.bits & 16 else level
        if stuffed:
            if bit != self.stuff_value():
                self.stuff_err = True
        elif quad:
            nib = pins ^ (15 if inv else 0)
            self.rsr = (self.rsr << 4 & 255 | nib) if msb else (self.rsr >> 4 | nib << 4)
        else:
            self.rsr = (self.rsr << 1 & 255 | bit) if msb else (self.rsr >> 1 | bit << 7)
            if not raw:
                self.crc_bit(bit)
        if not quad:
            self.prev_level = level
            if not raw:
                self.count_run(bit)

    def flags(self, v, carry=None):
        self.z = v == 0
        if carry is not None:
            self.c = bool(carry)

    def immediate(self, op, fn, i, k):
        a = self.r[i]
        carry = None
        keep = False
        if op == 8:
            v = [k, k << 8 | a & 255, a + k, a - k][fn]
            if fn > 1:
                carry = v < 0 or v > M16
        else:
            v = [a & k, a | k, a ^ k, a - k][fn]
            if fn == 3:
                carry, keep = v < 0, True
        v &= M16
        if not keep:
            self.r[i] = v
        if op == 9 or fn > 1:              # ldi and ldih leave the flags alone
            self.flags(v, carry)

    def alu(self, fn, i, src, pins):
        a = self.r[i]
        status = self.quiet | int(self.c) << 4 | int(self.f) << 5 | int(self.stuff_err) << 6 | int(self.missed) << 7
        b = (self.r + [self.tsr, self.rsr, self.crc & M16, self.crc >> 16, self.count, pins, status] + [0] * 5)[src]
        v = [b, a + b, a - b, a & b, a | b, a ^ b, b >> 1, (b << 8 | b >> 8) & M16][fn]
        carry = {1: v > M16, 2: v < 0, 6: b & 1}.get(fn)
        v &= M16
        self.r[i] = v
        self.flags(v, carry)

    def configure(self, i, k):
        if i == 0:
            self.period = self.period & 0xFF00 | k
        elif i == 1:
            self.period = self.period & 255 | k << 8
        elif i == 2:
            self.frac = k
        elif i == 3:
            self.phase = self.phase & 0xFF00 | k
        elif i == 4:
            self.phase = self.phase & 255 | k << 8
        elif i == 5:
            self.bits = k & 127
        elif i == 6:
            self.edge = k & 63
        elif 8 <= i <= 11:
            sh = 8 * (i - 8)
            self.poly = self.poly & ~(255 << sh) | k << sh
