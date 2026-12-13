# Teach the chip a new protocol

This page goes from a protocol on paper to a tested program, step by step. The example is **TinyLink**, a protocol that we invented for this page. No chip has a
circuit for it. Ours learns it with two small text files.

All code on this page was run in simulation exactly as it is printed here. The [instruction set](isa.md) explains every instruction.

```mermaid
flowchart TD
  a["1. Draw the signal,<br/>find the smallest time unit"]:::store --> b["2. Choose the settings<br/>of the lane"]:::store
  b --> c["3. Write the sender"]:::work
  c --> d["4. Write the receiver"]:::work
  d --> e["5. Assemble"]:::work
  e --> f["6. Test in simulation"]:::work
  f --> g{"Data right, and<br/>MISSED = 0?"}:::ctl
  g -->|no| h["Look at the waveform,<br/>correct the program"]:::bad
  h --> e
  g -->|yes| i["7. Run it on the chip<br/>or the FPGA"]:::ctl
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef bad fill:#fecaca,stroke:#475569,color:#0f172a
```

## The assembly language in two minutes

A program is a text file that ends in `.pga`. One line is one instruction:

```
label:  instruction  operand, operand @t     ; comment
```

| Part | Meaning |
|---|---|
| `label:` | a name for this place, so that a jump can go there. Optional |
| `@t` | wait for the next tick, then do it. This is how a program keeps exact time |
| `; text` | a comment |
| `.equ UNIT 60` | gives a number a name. Calculations such as `UNIT*3/2` are allowed |

What a lane has:

| Name | What it is |
|---|---|
| P0 to P3, CK | 5 outputs. `out` always sends on P0. CK is meant for a clock |
| I0 to I3 | 4 inputs. I0 is special: the lane can follow the clock of the other side with it |
| r0 to r3 | 4 registers of 16 bits |
| TSR, RSR | the byte that is being sent, the byte that is being received |
| tick | comes every PERIOD clock cycles. One cycle is 1/60 microsecond |
| queues | `pull` takes a byte from the computer, `push` gives one to the computer |

The instructions that you need most:

| Instruction | What it does |
|---|---|
| `pin p0=1 @t` | at the next tick, set P0 to 1 |
| `out 8 @t` | send 8 bits, one per tick |
| `in 8 @t` | receive 8 bits, one per tick |
| `wait rise, i0, sync` | wait until I0 goes from 0 to 1, and count the ticks from this moment |
| `pull tsr`, `push rsr` | next byte from the computer, received byte to the computer |
| `jmp !i0, there` | jump if I0 is 0. There are [15 conditions](isa.md#jumps) |
| `djnz r0, there` | r0 = r0 - 1, jump if it is not 0 yet: a loop |

## 1. Draw the signal

TinyLink uses one wire that rests at 0. The smallest unit of time is 1 microsecond.

| Part | Wire, one digit per unit |
|---|---|
| start mark | `1 1 1 1 0` |
| a bit with value 0 | `1 0 0` |
| a bit with value 1 | `1 1 0` |

One byte is: start mark, 8 data bits with the highest first, 1 check bit. The check bit makes the number of ones even.

```
            start mark      bit = 1     bit = 0
wire      ┌───────────┐  ┌─────┐  ┌──┐
        ──┘           └──┘     └──┘  └─────
unit       1  1  1  1  0  1  1  0  1  0  0
```

**Rule:** the smallest unit becomes the tick. Here that is 60 clock cycles.

## 2. Choose the settings

Many parts of protocols are already there as settings. Look here before you write a loop:

| The protocol has ... | Use |
|---|---|
| a fixed speed | `cfg period` and, for speeds that do not divide evenly, `cfg frac` |
| the highest bit first | `cfg bits, MSB` |
| a separate clock wire | `side 0`, `side 1` or `side toggle` at any instruction that also accepts `@t` |
| a clock wire from the other side | `wait rise, i1` |
| no clock wire, the receiver must follow | `wait ..., sync` at a known edge, or `cfg edge` to follow every edge |
| a parity bit or a CRC | `cfg poly`, then `out n, crc` |
| stuffed bits or NRZI (USB, CAN, HDLC) | `cfg bits, NRZI + 6` and similar |
| a wire that several devices share | connect the pin as *open drain*, and `jmp collision` |
| a time limit | `wait ..., timeout`, then `jmp timeout` |

TinyLink needs three of them: the period, the highest bit first, and a check bit. A CRC with the polynomial 1 is exactly an even parity bit.

## 3. The sender

Save this as `programs/tinylink_tx.pga`:

```
; TinyLink sender.   P0 = the wire      queue in: the bytes to send
.equ UNIT 60                 ; clock cycles per unit: 60 MHz x 1 us

        cfg  period, UNIT    ; one tick per unit
        cfg  bits, MSB       ; highest bit first
        cfg  poly, 1         ; a CRC with polynomial 1 is an even parity bit
        pin  p0=0            ; the wire rests at 0
        dir  p0=1            ; drive it
next:   pull tsr             ; wait for a byte
        clr  crc0
        ldi  r0, 8           ; 8 data bits
        pin  p0=1 @t         ; start mark: 4 units high
        nop  @t
        nop  @t
        nop  @t
        pin  p0=0 @t         ; 1 unit low
bit:    pin  p0=1 @t         ; every bit: 1 unit high,
        out  1 @t            ;            1 unit data,
        pin  p0=0 @t         ;            1 unit low
        djnz r0, bit
        pin  p0=1 @t         ; the check bit looks like a data bit
        out  1, crc @t
        pin  p0=0 @t
        jmp  next
```

Read it next to the table of step 1: **one line with `@t` for each unit**. The lines without `@t` need one cycle each and fit easily between two ticks.

## 4. The receiver

The receiver does not know when a byte comes. Each bit begins with an edge from 0 to 1, so it starts counting again at every edge. 1.5 units after the edge is the
middle of the data unit, the safest place to look:

```
            data bit = 1            data bit = 0
wire      ┌───────────┐           ┌─────┐
        ──┘           └─────    ──┘     └───────────
          ^        ^              ^        ^
        edge    look: 1         edge    look: 0
          |--1.5---|              |--1.5---|
```

A start mark is the only thing that is still high after 2.5 units. Save this as `programs/tinylink_rx.pga`:

```
; TinyLink receiver.   I0 = the wire     queue out: the bytes whose check bit was right
.equ UNIT 60

        cfg  period, UNIT
        cfg  phase, UNIT*3/2 ; after an edge, the next tick comes 1.5 units later
        cfg  bits, MSB
        cfg  poly, 1
start:  wait rise, i0, sync  ; an edge: is it a start mark?
        nop  @t              ; 1.5 units after the edge
        nop  @t              ; 2.5 units: only a start mark is still high here
        jmp  !i0, start
        clr  crc0
        ldi  r0, 8
bit:    wait rise, i0, sync  ; every bit brings its own edge
        in   1 @t            ; 1.5 units later: the middle of the data unit
        djnz r0, bit
        mov  r2, rsr         ; keep the byte
        wait rise, i0, sync
        in   1 @t            ; the check bit goes through the CRC too
        mov  r1, crcl        ; now the CRC must be 0
        andi r1, 1
        jmp  nz, start       ; wrong: forget this byte
        push r2
        jmp  start
```

```mermaid
flowchart TD
  a["Wait for an edge"]:::work --> b{"Still high<br/>after 2.5 units?"}:::ctl
  b -->|no| a
  b -->|yes: start mark| c["8 times: wait for the edge,<br/>look after 1.5 units"]:::work
  c --> d["Receive the check bit"]:::work
  d --> e{"CRC = 0?"}:::ctl
  e -->|no| x["Forget the byte"]:::bad
  e -->|yes| p["Give the byte<br/>to the computer"]:::store
  x --> a
  p --> a
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef bad fill:#fecaca,stroke:#475569,color:#0f172a
```

## 5. Assemble

```
python3 tools/pgasm.py programs/tinylink_tx.pga              # show the listing
python3 tools/pgasm.py programs/tinylink_tx.pga -D UNIT=120  # half the speed
```

The listing shows address, machine code and your text. The last line must be `25 of 256 instructions used`. The receiver needs 26. If something is wrong, the
assembler names the line:

| Message | Reason |
|---|---|
| `unknown name or bad number 'x'` | a label or an `.equ` is missing or misspelled |
| `'jmp' cannot use @t or side` | jumps, `ldi`, `addi` and similar have no room for it. Put `nop @t` before |
| `'300' = 300 does not fit (0..255)` | the number is too large for this instruction |
| `program has 270 instructions, the memory holds 256` | the program is too long |

## 6. Test in simulation

The test plays the device at the other end of the wire. It should follow the table of step 1 and not your program, so that a mistake cannot hide. Save this as
`tb/system/test_tinylink.py`:

```python
import random
import cocotb
from cocotb.triggers import Timer
from common import NS, new_chip, program
from test_protocols import wait_level

UNIT = 1000 * NS                                        # 1 us


def units(byte):
    """The wire, one level per unit, as the table of the protocol says."""
    bits = [(byte >> i) & 1 for i in range(7, -1, -1)]
    bits.append(sum(bits) % 2)                          # check bit
    return [1, 1, 1, 1, 0] + [u for b in bits for u in (1, b, 0)]


@cocotb.test()
async def sender(dut):
    """Look at the wire in the middle of every unit."""
    c = await new_chip(dut)
    pg = c.pg

    def setup():
        pg.load(0, program("tinylink_tx"))              # assemble and load into lane 0
        pg.out("uo2", 0, 0)                             # pin uo2 shows P0 of lane 0
        pg.start(0)
    await c.call(setup)
    await wait_level(c, "uo2", 0)                       # the lane runs: the wire rests at 0
    for byte in (0x00, 0xFF, 0xA5, 0x01):
        task = cocotb.start_soon(c.call(pg.send, 0, [byte]))
        await wait_level(c, "uo2", 1)
        await Timer(UNIT // 2, "ps")
        seen = []
        for _ in units(byte):
            seen.append(c.level("uo2"))
            await Timer(UNIT, "ps")
        await task
        assert seen == units(byte)
    assert await c.call(pg.reg, 6) == 0, "a deadline was missed"


@cocotb.test()
async def receiver(dut):
    """Play the other side, 2 % too fast, 2 % too slow, and once with a wrong check bit."""
    c = await new_chip(dut)
    pg = c.pg
    c.drive("ui3", 0)

    def setup():
        pg.load(1, program("tinylink_rx"))
        pg.inp(1, 0, "ui3")                             # I0 of lane 1 listens to pin ui3
        pg.start(1)
    await c.call(setup)
    good = []
    for unit, broken in ((UNIT, 0), (UNIT * 98 // 100, 0), (UNIT, 1), (UNIT * 102 // 100, 0)):
        byte = random.getrandbits(8)
        wire = units(byte)
        if broken:
            wire[-2] ^= 1                               # the check bit
        else:
            good.append(byte)
        for level in wire:
            c.drive("ui3", level)
            await Timer(unit, "ps")
    await Timer(5 * UNIT, "ps")
    assert await c.call(pg.recv, 1) == bytes(good)
    assert await c.call(pg.reg, 6) == 0, "a deadline was missed"
```

Run it (the [first page](start-here.md) says what to install):

```
make -C tb/system COCOTB_TEST_MODULES=test_tinylink
make -C tb/system COCOTB_TEST_MODULES=test_tinylink WAVES=1   # also writes tb.fst for GTKWave
```

Both tests must say PASS.

### How fast can it go?

Each pair of instructions with `@t` leaves UNIT cycles for everything in between. If that is not enough, the tick is late and the chip sets the MISSED bit of the lane.
We let lane 0 send 60 random bytes to lane 1 and made the unit shorter and shorter:

| UNIT (cycles) | Data | MISSED | |
|---|---|---|---|
| 60 down to 6 | right | 0 | fine, up to 10 million units per second |
| 5 | right | receiver | **warning**: it works by luck |
| 4 and 3 | right | both lanes | too fast for this program |

So do not only compare the data. Always read MISSED too: `pg.reg(6)` must be 0.

### If it does not work

| You see | Look for |
|---|---|
| nothing on the pin | `dir p0=1` is missing, the pin is not connected with `pg.out`, or the lane was not started |
| the lane stands still | read `pg.reg(0x48 + lane)`: the address of the instruction where it waits. Compare with the listing |
| bits in the wrong order | `cfg bits, MSB` |
| every byte is shifted by one bit | the first tick after `sync`: check `cfg phase` |
| MISSED is not 0 | too many instructions between two `@t`. Prepare values earlier |
| HALTED is not 0 (`pg.reg(5)`) | the lane ran into `halt` or into an illegal instruction |

## 7. On the chip or the FPGA

The same driver, `tools/polyglot.py`, works everywhere. It needs one function from you: `xfer(data)` makes one SPI transfer (mode 0, CS low all the time) and returns the
bytes that came back. Start Python with `PYTHONPATH=tools` so that it finds the driver.

```python
import pgasm
from polyglot import Polyglot

pg = Polyglot(xfer)
pg.load(0, pgasm.assemble_file("programs/tinylink_tx.pga"))
pg.load(1, pgasm.assemble_file("programs/tinylink_rx.pga"))
pg.out("uo2", 0, 0)          # pin uo2 = P0 of lane 0
pg.inp(1, 0, "uo2")          # I0 of lane 1 listens to the same pin, no wire needed
pg.start(0, 1)               # both start in the same clock cycle
pg.send(0, b"hello")
print(pg.recv(1, 5))         # b'hello'
```

For a real device, use one of the pins ui3 to ui7 or uio0 to uio7 as the input. See the [pin map](blocks/pinmux.md) for the pins and modes.

TinyLink itself was only run in simulation, not on the FPGA.

## What the chip cannot do

| Limit | Value |
|---|---|
| program length | 256 instructions per lane. A protocol may use several lanes |
| shortest time step | one clock cycle, 16.7 ns |
| reaction to an input | 2 to 3 cycles later, because of the safety flip-flops |
| voltage | the pins are digital. Ethernet, USB or CAN cables need extra parts |

## Next

* Every instruction: [instruction set](isa.md).
* Real examples, from easy to hard: `ws2812`, `uart_tx`, `uart_rx`, `spi_host`, `i2c_host`, `can_tx`, `usb_device`. See [the programs](programs.md).
