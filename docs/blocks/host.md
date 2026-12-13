# Host port (`rtl/pg_host.sv`)

**Job:** let a computer load programs, move data and change settings. On the Tiny Tapeout demo board the
computer is the RP2350.

It is a normal SPI target: mode 0, highest bit first, SCK up to a quarter of the chip clock (15 MHz).

| Pin | Signal |
|---|---|
| ui0 | SCK |
| ui1 | CS_n |
| ui2 | MOSI |
| uo0 | MISO |
| uo1 | interrupt |

## One transfer

```mermaid
flowchart TD
  idle["CS_n high:<br/>nothing to do"]:::out -->|CS_n low| cmd["Byte 0: command<br/>read or write, space, part"]:::work
  cmd --> adr["Byte 1: address"]:::work
  adr -->|read| fil["Filler byte (reads only)<br/>queues: the fill level"]:::work
  adr -->|write| dat["Data bytes<br/>the address counts<br/>up by itself"]:::work
  fil --> dat
  dat -->|next byte| dat
  dat -->|CS_n high| idle
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

| Space | What it reaches |
|---|---|
| 0 | registers: run, interrupts, pin map, status |
| 1 | program memory of one lane |
| 2 | queues of one lane |
| 3 | data memory |

Command byte: `[7]` 1 = write, `[6:4]` space, `[3:0]` part (the lane, or the upper address bits of the
data memory). While the command byte comes in, the chip already sends the interrupt flags.

`tools/polyglot.py` does all of this for you:

```python
pg.load(0, program("uart_tx"))     # program into lane 0
pg.out("uo2", 0, 0)                # chip pin uo2 = P0 of lane 0
pg.start(0)
pg.send(0, b"Hello")
```

## Registers (space 0)

| Address | Name | Meaning |
|---|---|---|
| 00 | ID | always 0x50 ("P") |
| 01 | LANES | 8 |
| 02 | RUN | one bit per lane. A stopped lane is in reset. Several lanes can start in the same cycle |
| 03 | IRQ | one bit per lane, set by `irq`; write 1 to clear |
| 04 | IRQ_MASK | which lanes may raise the interrupt pin |
| 05 | HALTED | the lane executed `halt` or an illegal instruction |
| 06 | MISSED | the lane missed a deadline |
| 07 | ILLEGAL | read: illegal instruction. Write 1: empty both queues of the lane |
| 08 | RX_READY | the receive queue holds something |
| 09 | TX_EMPTY | the transmit queue is empty |
| 0A | EVENT | the 4 event flags; write 1 to set |
| 10-1D | OUT_CFG | output map: uio0-7, then uo2-7, see [pin map](pinmux.md) |
| 20-2F | IN_CFG | input map, 2 bytes per lane: I1 I0, then I3 I2 |
| 40-47 | ROUTE | 0 = pull from the computer, 8 + n = pull from the receive queue of lane n |
| 48-4F | PC | the instruction a running lane is at, to see where a program hangs |

## How it is tested

`tb/unit/tb_host.sv`: an SPI controller reads and writes everything, at the fastest clock and at a slow,
odd one, and stops in the middle of a transfer. All system tests use the port as well.

The details are in the [verification plan](../verification/host.md).
