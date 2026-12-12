#!/usr/bin/env python3
"""Random programs for tb_lane.sv.

Runs random instructions with random pins on the reference model (tools/pgsim.py) and writes, for
every clock cycle, the inputs and everything the lane must show. tb_lane.sv replays the file on
the RTL.    python3 gen_vectors.py <seed> <programs> <cycles per program> > vectors.txt
"""
import os
import random
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools"))
from pgsim import Lane  # noqa: E402


def instruction(rnd):
    """A random instruction; the mix favours the ones that keep the program going."""
    op = rnd.choices(range(16), [10, 8, 16, 16, 8, 8, 5, 2, 8, 6, 14, 5, 8, 6, 5, 0])[0]
    w = op << 12 | rnd.getrandbits(12)
    if op == 0:
        sub = rnd.choices(range(8), [2, 0.15, 1, 4, 1, 2, 4, 3])[0]
        w = w & ~0x1E0 | sub << 5
    if op in (2, 3):
        n = rnd.choice([0, 1, 1, 2, 3, 5, 8, 15])
        w = w & ~0x1F4 | n << 5 | (rnd.random() < 0.3) << 4 | (rnd.random() < 0.15) << 2
    if op == 4 and rnd.random() < 0.7:
        w |= 4                                              # with timeout
    if rnd.random() < 0.002:
        w = 0xF000 | rnd.getrandbits(12)                    # illegal
    return w


def program(rnd):
    cfg = lambda i, v: 13 << 12 | i << 8 | v                # noqa: E731
    p = [cfg(0, rnd.choice([1, 2, 3, 4, 6, 9])), cfg(2, rnd.choice([0, 0, 128, rnd.getrandbits(8)])),
         cfg(3, rnd.randint(0, 6)), cfg(5, rnd.getrandbits(7) & rnd.choice([127, 127, 120])),
         cfg(6, rnd.getrandbits(6)), 8 << 12 | 3 << 8 | rnd.randint(0, 9)]
    p += [cfg(8 + i, rnd.getrandbits(8)) for i in range(rnd.choice([0, 1, 2, 4]))]
    while len(p) < 256:
        w = instruction(rnd)
        if w >> 12 == 13 and (w >> 8 & 15) in (1, 4):       # keep PERIOD and PHASE short
            w &= ~0xFF
        if w >> 12 == 11 and (w >> 4 & 15) in (3, 4) and rnd.random() < 0.9:
            w ^= 0x40
        p.append(w)
    return p


def main(seed, programs, cycles):
    rnd = random.Random(seed)
    for _ in range(programs):
        prog = program(rnd)
        print("P " + " ".join("%04x" % w for w in prog))
        m = Lane(prog)
        pins, evt = 15, 0
        flip = rnd.choice([0.02, 0.1, 0.4])
        for _ in range(cycles):
            for b in range(4):
                if rnd.random() < flip:
                    pins ^= 1 << b
            if rnd.random() < 0.1:
                evt = rnd.getrandbits(4)
            txq = rnd.getrandbits(8) if rnd.random() < 0.7 else None
            empty = rnd.random() < 0.5
            ready = rnd.random() < 0.8
            running = m.started and not m.halted
            ack = running and m.prog[m.pc] >> 12 == 14 and rnd.random() < 0.4
            data = rnd.getrandbits(8)
            before = (m.pc, m.out, m.dir, m.halted, m.illegal, m.missed, m.r[:], m.tsr, m.rsr, m.crc,
                      m.z, m.c, m.f, m.stuff_err, m.quiet)
            a = m.step(pins, txq, empty, ready, evt, ack, data)
            mem = a["mem"] or (0, 0, 0)
            push = a["push"]
            # inputs, then the state before the clock edge, then the actions in this cycle
            print("C %x %x %x %x %x %x %x %x" %
                  (pins, txq or 0, txq is not None, empty, ready, evt, ack, data), end="  ")
            pc, out, dr, h, i, ms, r, tsr, rsr, crc, z, c, f, se, q = before
            print("%x %x %x %x" % (pc, out, dr, h << 2 | i << 1 | ms), end=" ")
            print("%x %x %x %x %x %x %x" % (*r, tsr, rsr, crc), end=" ")
            print("%x %x" % (int(z) << 3 | int(c) << 2 | int(f) << 1 | int(se), q), end="  ")
            print("%x %x %x %x %x %x" % (a["pop"], push is not None, push or 0, a["irq"], a["set"], a["clr"]), end=" ")
            print("%x %x %x %x" % (a["mem"] is not None, *mem))
    print("E")


if __name__ == "__main__":
    main(*(int(x) for x in sys.argv[1:4]))
