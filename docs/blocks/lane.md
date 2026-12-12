# Lane (`rtl/pg_lane.sv`)

**Job:** run one program. One lane plays one side of one protocol.

![Lane](../img/lane.svg)

## What happens in one clock cycle

![Cycle](../img/lane_cycle.svg)

There is no pipeline that the programmer must think about. The program memory has a register at its
output, and that register *is* the instruction register. While an instruction acts, the address of the
next one is already at the memory. This works for jumps too, so every instruction takes one cycle.

While a lane waits, its memory is not clocked. That saves power.

## Registers

| Name | Bits | Use |
|---|---|---|
| r0 - r3 | 16 | anything. r3 is also the timeout of `wait` |
| tsr, rsr | 8 | transmit and receive shift registers, in the [bit path](bitpath.md) |
| crcl, crch | 16 + 16 | the two halves of the CRC |
| z, c, f | 1 | last result was zero / carry / the last `wait` timed out |
| link | 8 | return address of `call` (one level) |

## Pins

A lane has four outputs P0-P3 with a direction each, a clock output CK, and four inputs I0-I3. Many
instructions can change CK at the same time as they do their work (`side 0`, `side 1`, `side t`). This
is why SPI needs only two instructions per bit.

## The deadline check

![Timebase](../img/wave_uart.svg)

A lane is *armed* after an instruction used a tick. If the next tick passes and no instruction used it,
the program was too slow and the MISSED flag turns on. Waiting on purpose is not a mistake: `wait`,
`sync` and a `pull` from an empty queue switch the check off until the next `@t`.

The flag stays on until `clr flags`. The computer can read it, and the program can test it
(`jmp missed`). A pull that must never wait is written `pull tsr, busy`: then an empty queue *is* a
missed deadline.

## One adder

`add`, `sub`, `cmpi`, `djnz`, the timeout of `wait` and the pointer step of `ld`/`st` never happen in
the same cycle. They share one 16-bit adder.

## How it is tested

* **Lockstep** (`tb/lane`): `tools/pgsim.py` describes the lane a second time, in Python. Random
  programs run on both, and all registers, flags and outputs are compared in every clock cycle.
* **Mutation check** (`tb/lane/mutate.py`): puts 21 different bugs into the RTL, one after the other.
  The lockstep test must find each of them.
