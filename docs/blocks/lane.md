# Lane (`rtl/pg_lane.sv`)

**Job:** run one program. One lane plays one side of one protocol.

```mermaid
flowchart LR
  inp["from the pin map<br/>I0-I3"]:::out
  prog["Program memory<br/>256 x 16 bit"]:::store
  time["Timebase<br/>gives the tick"]:::work
  ctl["Control<br/>which instruction,<br/>act now or wait?"]:::ctl
  dead["Deadline check<br/>MISSED flag"]:::ctl
  regs["Registers<br/>r0 r1 r2 r3, flags z c f"]:::store
  alu["Arithmetic<br/>one adder for everything"]:::work
  bits["Bit path<br/>TSR, RSR, CRC,<br/>stuffing, NRZI"]:::work
  pins["Pin registers<br/>P0-P3, CK, directions"]:::store
  out["to the pin map"]:::out
  q["Queues<br/>and data memory"]:::out
  prog -->|instruction| ctl
  ctl -->|next address| prog
  time ==>|tick| ctl
  time ==>|tick| dead
  ctl -.-> dead
  ctl --> regs
  regs <--> alu
  ctl -->|one bit now| bits
  ctl -->|"pin, tog, side"| pins
  bits --> pins --> out
  inp --> bits
  inp -->|edges| time
  inp -->|"wait, jmp"| ctl
  regs <--> q
  bits <--> q
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

## What happens in one clock cycle

```mermaid
flowchart TD
  s["New clock cycle:<br/>look at the instruction"]:::out --> t{"Marked @t?"}:::ctl
  t -->|yes| k{"Is the tick now?"}:::ctl
  t -->|no| r{"Can it act?<br/>(queue has data, pin has<br/>the right level, ...)"}:::ctl
  k -->|yes| r
  k -->|no| w["Wait.<br/>Same instruction next cycle,<br/>program memory sleeps"]:::work
  r -->|yes| a["Act:<br/>change registers and pins"]:::work
  r -->|no| w
  a --> m{"Last bit of OUT n / IN n,<br/>or any other instruction?"}:::ctl
  m -->|yes| n["Read the next instruction<br/>from the program memory"]:::work
  m -->|"no, more bits"| w
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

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
instructions can change CK at the same time as they do their work (`side 0`, `side 1`, `side toggle`). This
is why SPI needs only two instructions per bit.

## The deadline check

```
bit                  start   0     1     0     1     0     0     1     0   stop
TX pin        ──────┐           ┌─────┐     ┌─────┐           ┌─────┐     ┌───────────
                    └───────────┘     └─────┘     └───────────┘     └─────┘
tick                ^     ^     ^     ^     ^     ^     ^     ^     ^     ^     ^
instruction   pull  pin   |---------------- out 8 @t -----------------|   pin
```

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

The details are in the [verification plan](../verification/lane.md).
