#!/usr/bin/env python3
"""Run the loopback tests on the FPGA board, from the PC.

  python3 fpga/run_board.py [seconds]        BOARD=root@chameleon96.local

Needs: the image loaded (fpga/load.sh) and ssh access to the board.
"""
import os
import struct
import subprocess
import sys
import time

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))
import loopback  # noqa: E402
import pgasm  # noqa: E402
from polyglot import Polyglot  # noqa: E402

READY = 0x1F31                             # chip running, CS high, uio0-1 and uio2-3 tied


def program(name, **defines):
    return pgasm.assemble_file(os.path.join(ROOT, "programs", name + ".pga"), defines)


class Board:
    def __init__(self, host):
        self.p = subprocess.Popen(["ssh", "-o", "LogLevel=ERROR", host, "/root/pgbridge"],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def ask(self, msg, n):
        self.p.stdin.write(msg)
        self.p.stdin.flush()
        r = self.p.stdout.read(n)
        if len(r) != n:
            raise RuntimeError("the board stopped answering")
        return r

    def xfer(self, data):
        return self.ask(b"X" + struct.pack("<H", len(data)) + data, len(data))

    def read(self, reg):
        return struct.unpack("<I", self.ask(bytes([ord("R"), reg]), 4))[0]

    def write(self, reg, value):
        self.ask(b"W" + struct.pack("<BI", reg, value), 0)


def main():
    seconds = float(sys.argv[1]) if len(sys.argv) > 1 else 20
    b = Board(os.environ.get("BOARD", "root@chameleon96.local"))
    print("ID        %08x" % b.read(0))
    t, c = time.time(), b.read(1)
    time.sleep(2)
    print("clock     %.1f MHz" % (((b.read(1) - c) & 0xFFFFFFFF) / (time.time() - t) / 1e6))
    b.write(3, READY | 2)
    b.write(3, READY)
    pg = Polyglot(b.xfer)
    print("chip ID   %s, %d lanes" % (chr(pg.reg(0)), pg.reg(1)))
    for name, setup, one in (("UART + SPI + I2C + CAN", loopback.setup_all, loopback.round_all),
                             ("Ethernet 10 Mbit/s", loopback.setup_ethernet, loopback.round_ethernet),
                             ("bridge UART to UART", loopback.setup_bridge, loopback.round_bridge)):
        setup(pg, program)
        end, rounds, total = time.time() + seconds, 0, 0
        while time.time() < end:
            total += one(pg)
            rounds += 1
        print("%-24s %6d rounds, %8d bytes, no errors" % (name, rounds, total))


if __name__ == "__main__":
    main()
