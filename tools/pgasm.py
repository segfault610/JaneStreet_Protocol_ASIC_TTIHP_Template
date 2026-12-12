#!/usr/bin/env python3
"""Polyglot assembler: turns a program (.pga text) into 16-bit instruction words.

    python3 tools/pgasm.py programs/uart_tx.pga                 # listing on the screen
    python3 tools/pgasm.py programs/uart_tx.pga -o uart_tx.hex  # one hex word per line
    python3 tools/pgasm.py programs/uart_tx.pga -D PERIOD=434   # change a .equ value

The language is described in docs/isa.md. No imports beyond "re" and "sys", so the same file
also runs under MicroPython on the demo board.
"""
import re
import sys

ALU_SRC = {"r0": 0, "r1": 1, "r2": 2, "r3": 3, "tsr": 4, "rsr": 5, "crcl": 6, "crch": 7,
           "time": 8, "pins": 9, "status": 10}
MOVS_DST = {"tsr": 0, "crcl": 1, "crch": 2, "period": 3, "phase": 4, "outs": 5, "dirs": 6}
CFG = {"period": (0, 2), "frac": (2, 1), "phase": (3, 2), "bits": (5, 1), "edge": (6, 1), "poly": (8, 4)}
COND = {"": 0, "z": 1, "nz": 2, "c": 3, "nc": 4, "i0": 5, "!i0": 6, "i1": 7, "!i1": 8, "timeout": 9,
        "txempty": 10, "rxfull": 11, "idle": 12, "stufferr": 13, "collision": 14, "missed": 15}
ALU = {"mov": 0, "add": 1, "sub": 2, "and": 3, "or": 4, "xor": 5, "shr": 6, "swp": 7}
IMM = {"ldi": (8, 0), "ldih": (8, 1), "addi": (8, 2), "subi": (8, 3),
       "andi": (9, 0), "ori": (9, 1), "xori": (9, 2), "cmpi": (9, 3)}
WAIT = {"low": 0, "high": 1, "rise": 2, "fall": 3, "edge": 4, "event": 5}
FLAGS = {"out": ("raw", "inv", "quad"), "in": ("raw", "inv", "quad"), "wait": ("sync", "timeout"),
         "pull": ("high", "busy"), "push": ("high",), "ld": ("inc",), "st": ("inc",)}
CLR = {"crc0": 1, "crc1": 2, "path": 4, "flags": 8}
# bits for "cfg bits" and "cfg edge"
NAMES = {"STUFF_SAME": 8, "NRZI": 16, "MSB": 32, "DIFF": 64, "SYNC_RISE": 1, "SYNC_FALL": 2, "SYNC_BOTH": 3}


class AsmError(Exception):
    pass


def assemble(text, defines=None):
    """Return (list of words, listing lines). 'defines' overrides .equ values."""
    defines = dict(defines or {})
    symbols = dict(NAMES)
    symbols.update(defines)
    lines = []

    def value(tok, lo, hi):
        if not re.match(r"^[\w\s+\-*/()|&^~<>]+$", tok):
            raise AsmError("bad number '%s'" % tok)
        try:
            v = int(eval(tok.replace("/", "//"), {"__builtins__": {}}, symbols))
        except Exception:
            raise AsmError("unknown name or bad number '%s'" % tok)
        if v < lo or v > hi:
            raise AsmError("'%s' = %d does not fit (%d..%d)" % (tok, v, lo, hi))
        return v

    # ---- pass 1: labels, .equ, and the number of words of each line ------------------------
    addr = 0
    for num, full in enumerate(text.split("\n"), 1):
        src = full.split(";")[0].strip()
        try:
            m = re.match(r"^(\w+)\s*:\s*(.*)$", src)
            if m:
                if m.group(1) in symbols:
                    raise AsmError("'%s' is defined twice" % m.group(1))
                symbols[m.group(1)] = addr
                src = m.group(2).strip()
            if not src:
                continue
            if src.split()[0] == ".equ":
                _, name, expr = src.split(None, 2)
                if name not in defines:
                    symbols[name] = value(expr, -(1 << 40), 1 << 40)
                continue
            words = 1
            if src.split()[0] == "cfg":
                words = CFG.get((src.split() + [""])[1].rstrip(","), (0, 1))[1]
            lines.append((num, addr, src, full))
            addr += words
        except AsmError as e:
            raise AsmError("line %d: %s\n    %s" % (num, e, full.strip()))
    if addr > 256:
        raise AsmError("program has %d instructions, the memory holds 256" % addr)

    # ---- pass 2: code ----------------------------------------------------------------------
    def encode(src):
        # modifiers at the end: "@t" and "side 0|1|toggle" (or an expression without spaces)
        t = 0
        side = 0
        m = re.search(r"\s*\bside\s+(\S+)", src)
        if m:
            side = 1 if m.group(1) == "toggle" else 2 + value(m.group(1), 0, 1)
            src = src[:m.start()] + src[m.end():]
        if "@t" in src:
            t = 1
            src = src.replace("@t", " ")
        parts = src.strip().split(None, 1)
        op = parts[0]
        args = [a.strip() for a in parts[1].split(",")] if len(parts) > 1 else []
        flags = []
        while len(args) > 1 and args[-1] in FLAGS.get(op, ()):
            flags.append(args.pop())

        def flag(name):
            return 1 if name in flags else 0

        def reg(tok):
            if tok not in ("r0", "r1", "r2", "r3"):
                raise AsmError("expected r0..r3, got '%s'" % tok)
            return int(tok[1])

        def need(n):
            if len(args) != n:
                raise AsmError("'%s' takes %d operand(s), got %d" % (op, n, len(args)))

        def common(opcode, arg):
            return (opcode << 12) | (t << 11) | (side << 9) | arg

        def misc(sub, arg=0):
            return common(0, (sub << 5) | arg)

        def mask(tok, names, table=None):
            v = 0
            for p in tok.split("+"):
                if p.strip() not in names:
                    raise AsmError("unknown '%s'" % p.strip())
                v |= names[p.strip()]
            return v

        plain = False        # instruction formats without room for @t / side
        djnz_side = False
        if op == "nop":
            need(0); w = [misc(0)]
        elif op == "halt":
            need(0); w = [misc(1)]
        elif op == "ret":
            need(0); w = [misc(2)]
        elif op == "sync":
            w = [misc(3, {"": 0, "phase": 0, "period": 1}[args[0] if args else ""])]
        elif op == "irq":
            need(0); w = [misc(4)]
        elif op == "sig":
            need(1); w = [misc(5, value(args[0], 0, 15))]
        elif op == "clr":
            need(1); w = [misc(6, mask(args[0], CLR))]
        elif op == "tog":
            need(1); w = [misc(7, mask(args[0], {"p0": 1, "p1": 2, "p2": 4, "p3": 8, "ck": 16}))]
        elif op in ("pin", "dir"):
            # pin p0=1 p1=0     dir p0=1
            m = v = 0
            for item in " ".join(args).split():
                g = re.match(r"^p([0-3])=([01])$", item)
                if not g:
                    raise AsmError("write it like p0=1, got '%s'" % item)
                m |= 1 << int(g.group(1))
                v |= int(g.group(2)) << int(g.group(1))
            w = [common(1, ((op == "dir") << 8) | (m << 4) | v)]
        elif op == "out":
            src_code = {"tsr": 0, "crc": 1, "zero": 2, "one": 3}
            if len(args) == 1:
                args.append("tsr")
            need(2)
            if args[1] not in src_code:
                raise AsmError("out source must be tsr, crc, zero or one")
            w = [common(2, (value(args[0], 0, 15) << 5) | (flag("raw") << 4) | (flag("inv") << 3) |
                        (flag("quad") << 2) | src_code[args[1]])]
        elif op == "in":
            if len(args) == 1:
                args.append("i0")
            need(2)
            if not re.match(r"^i[0-3]$", args[1]):
                raise AsmError("in pin must be i0..i3")
            w = [common(3, (value(args[0], 0, 15) << 5) | (flag("raw") << 4) | (flag("inv") << 3) |
                        (flag("quad") << 2) | int(args[1][1]))]
        elif op == "wait":
            need(2)
            if args[0] == "event":
                idx = value(args[1], 0, 3)
            elif re.match(r"^i[0-3]$", args[1]):
                idx = int(args[1][1])
            else:
                raise AsmError("wait pin must be i0..i3")
            if args[0] not in WAIT:
                raise AsmError("unknown wait '%s'" % args[0])
            w = [common(4, (WAIT[args[0]] << 6) | (idx << 4) | (flag("sync") << 3) | (flag("timeout") << 2))]
        elif op == "jmp":
            plain = True
            if len(args) == 1:
                args.insert(0, "")
            need(2)
            if args[0] not in COND:
                raise AsmError("unknown condition '%s'" % args[0])
            w = [(5 << 12) | (COND[args[0]] << 8) | value(args[1], 0, 255)]
        elif op == "djnz":
            plain = djnz_side = True
            need(2)
            w = [(6 << 12) | (side << 10) | (reg(args[0]) << 8) | value(args[1], 0, 255)]
        elif op == "call":
            plain = True
            need(1); w = [(7 << 12) | value(args[0], 0, 255)]
        elif op in IMM:
            plain = True
            need(2)
            w = [(IMM[op][0] << 12) | (IMM[op][1] << 10) | (reg(args[0]) << 8) | value(args[1], 0, 255)]
        elif op == "mov" and args and args[0] in MOVS_DST:
            need(2)
            w = [common(11, (MOVS_DST[args[0]] << 4) | reg(args[1]))]
        elif op in ALU:
            need(2)
            if args[1] not in ALU_SRC:
                raise AsmError("unknown source '%s'" % args[1])
            w = [common(10, (ALU[op] << 6) | (reg(args[0]) << 4) | ALU_SRC[args[1]])]
        elif op == "pull":
            need(1)
            sel = 4 if args[0] == "tsr" else reg(args[0])
            w = [common(12, (flag("busy") << 7) | (flag("high") << 6) | sel)]
        elif op == "push":
            need(1)
            sel = 4 if args[0] == "rsr" else reg(args[0])
            w = [common(12, (1 << 8) | (flag("high") << 6) | sel)]
        elif op == "cfg":
            plain = True
            need(2)
            if args[0] not in CFG:
                raise AsmError("unknown setting '%s'" % args[0])
            first, count = CFG[args[0]]
            v = value(args[1], 0, (1 << (8 * count)) - 1)
            w = [(13 << 12) | ((first + i) << 8) | ((v >> (8 * i)) & 255) for i in range(count)]
        elif op in ("ld", "st"):
            need(2)
            g = re.match(r"^\[(r[0-3])\]$", args[1])
            if not g:
                raise AsmError("address must be written [r0]..[r3]")
            if t:
                raise AsmError("ld/st cannot use @t")
            sel = 4 if args[0] == ("tsr" if op == "ld" else "rsr") else reg(args[0])
            if op == "ld" and "inc" in flags and args[0] == g.group(1):
                raise AsmError("ld with inc cannot load its own address register")
            w = [common(14, ((op == "st") << 8) | (flag("inc") << 7) | (reg(g.group(1)) << 4) | sel)]
        elif op == ".word":
            need(1); w = [value(args[0], 0, 65535)]
        else:
            raise AsmError("unknown instruction '%s'" % op)
        if plain and (t or (side and not djnz_side)):
            raise AsmError("'%s' cannot use @t%s" % (op, "" if djnz_side else " or side"))
        return w

    words = []
    listing = []
    for num, at, src, full in lines:
        try:
            w = encode(src)
        except AsmError as e:
            raise AsmError("line %d: %s\n    %s" % (num, e, full.strip()))
        listing.append("%02x  %s  %s" % (at, " ".join("%04x" % x for x in w), full.strip()))
        words += w
    return words, listing


def assemble_file(path, defines=None):
    with open(path) as fh:
        return assemble(fh.read(), defines)[0]


if __name__ == "__main__":
    import argparse
    ap = argparse.ArgumentParser(description="Polyglot assembler")
    ap.add_argument("source")
    ap.add_argument("-o", "--output", help="write one hex word per line")
    ap.add_argument("-D", dest="defs", action="append", default=[], metavar="NAME=VALUE")
    a = ap.parse_args()
    try:
        d = {x.split("=")[0]: int(x.split("=")[1], 0) for x in a.defs}
        code, out = assemble(open(a.source).read(), d)
    except (AsmError, OSError) as err:
        sys.exit("error: %s" % err)
    if a.output:
        with open(a.output, "w") as f:
            f.write("\n".join("%04x" % x for x in code) + "\n")
    print("\n".join(out))
    print("%d of 256 instructions used" % len(code))
