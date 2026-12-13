# Architecture

## The problem

A protocol is an agreement about *when* a wire is high or low. UART, SPI, I2C, CAN, USB and Ethernet
all send bits, but each one has its own timing, its own start and stop signs and its own error check.

A normal chip has one fixed circuit per protocol. After production nothing can be added. A normal
processor can play any protocol in software, but its timing is not exact: an interrupt or a slow
memory makes a bit come late.

Polyglot sits in between. It has **eight very small processors, called lanes**. Each lane plays one
side of one protocol, and its instructions can wait for an exact clock cycle.

## The whole chip

```mermaid
flowchart TD
  computer["Computer<br/>(RP2350 on the board)"]:::out
  subgraph chip["Polyglot chip"]
    host["Host port<br/>SPI target, registers"]:::ctl
    queues["Queues<br/>2048 bytes, 16 queues"]:::store
    subgraph lanes["8 lanes, all the same"]
      direction LR
      l0["Lane 0<br/>program memory,<br/>processor, timebase,<br/>bit path"]:::work
      l1["Lane 1"]:::work
      l7["... Lane 7"]:::work
    end
    mux["Pin map<br/>any lane to any pin"]:::ctl
  end
  wires["Wires to the outside<br/>UART, SPI, I2C, CAN,<br/>USB, Ethernet, ..."]:::out
  computer <-->|"SPI + interrupt"| host
  host -.->|programs| lanes
  host <-->|data| queues
  queues <-->|bytes| lanes
  lanes <-->|"5 outputs, 4 inputs<br/>per lane"| mux
  mux <-->|"19 pins"| wires
  host -.->|settings| mux
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

Colours in all diagrams: blue does work, yellow stores something, green is settings and control, grey
is outside of the block.

| Block | File | Job | Page |
|---|---|---|---|
| Host port | `rtl/pg_host.sv` | the computer loads programs, moves data and sets the pin map here | [host](blocks/host.md) |
| Lane | `rtl/pg_lane.sv` | runs one program, one instruction per clock | [lane](blocks/lane.md) |
| Timebase | `rtl/pg_timebase.sv` | gives a lane its ticks, follows the clock of the other side | [timebase](blocks/timebase.md) |
| Bit path | `rtl/pg_bitpath.sv` | shift registers, CRC, bit stuffing, line code | [bitpath](blocks/bitpath.md) |
| Queues | `rtl/pg_queues.sv` | one shared memory, cut into 16 queues | [queues](blocks/queues.md) |
| Memories | `rtl/pg_sram.sv` | wrapper around the SRAM blocks of the chip factory | [sram](blocks/sram.md) |
| Pin map | `rtl/pg_pinmux.sv` | connects any lane to any pin | [pinmux](blocks/pinmux.md) |
| Top level | `rtl/tt_um_segfault610_polyglot.sv` | only wiring | [top](blocks/top.md) |

## From a text file to a signal

```mermaid
flowchart LR
  a["uart_tx.pga<br/>a text file you write"]:::store --> b["pgasm.py<br/>assembler"]:::work --> c["16-bit words"]:::store --> d["polyglot.py<br/>driver on the computer"]:::work
  d -->|SPI| e["program memory<br/>of one lane"]:::store --> f["lane runs it<br/>one instruction per clock"]:::work --> g["signal on a pin"]:::out
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

A UART transmitter is nine instructions. This is the complete program:

```
        cfg  period, PERIOD  ; clock cycles per bit
        cfg  frac, FRAC      ; and 1/256 cycles, so that the speed is exact
        pin  p0=1            ; the line rests at 1
        dir  p0=1            ; drive the pin
next:   pull tsr             ; wait for a byte from the computer
        pin  p0=0 @t         ; start bit
        out  8 @t            ; 8 data bits, lowest first
        pin  p0=1 @t         ; stop bit
        jmp  next
```

`@t` means *wait for the next tick*. The ticks come from the timebase, one per bit. The pin changes
exactly at the ticks (`^`), no matter how long the instructions in between take:

```
bit                  start   0     1     0     1     0     0     1     0   stop
TX pin        ──────┐           ┌─────┐     ┌─────┐           ┌─────┐     ┌───────────
                    └───────────┘     └─────┘     └───────────┘     └─────┘
tick                ^     ^     ^     ^     ^     ^     ^     ^     ^     ^     ^
instruction   pull  pin   |---------------- out 8 @t -----------------|   pin
```

## Four ideas that make it different

The PIO blocks of the Raspberry Pi RP2040 were the starting point. PIO is excellent, but USB or
Ethernet on PIO needs a fast processor next to it that does the CRC, the bit stuffing and the
decisions. Here the lane does all of that alone.

**1. Deadlines instead of counted delays.** On PIO you add delays to instructions until every path has
the same length. Here an instruction says `@t` and the hardware waits. Both sides of an `if` may have
different lengths. If a program is ever too slow, the chip notices: the MISSED flag of the lane turns
on. A timing mistake can not hide.

**2. One rule to follow any clock.** A receiver must follow the clock of the sender. The timebase
restarts at an edge on the line, *but only once per tick*. This one rule works for UART, CAN and USB,
and also for the Manchester code of Ethernet, where every second edge is a trap.
See [timebase](blocks/timebase.md).

**3. A bit path with settings instead of protocols.** CRC, bit stuffing and NRZI exist in hardware,
but the polynomial, the stuffing rule and the line code are settings. CAN, USB and Ethernet use the
same circuit. So does a protocol that nobody asked for yet.

**4. Lanes work together.** A lane can read from the queue of another lane, so two programs make a
bridge (for example UART to SPI) with no computer. Four event flags let lanes start each other. And a
lane can play a memory chip: with `LD` and `ST` it reaches the shared memory directly.

## Numbers

| | |
|---|---|
| Lanes | 8, each with its own 256-instruction program |
| Clock | 60 MHz, one instruction per cycle, jumps included |
| Data memory | 2048 bytes: a transmit and a receive queue of 128 bytes per lane |
| Pins | 8 in/out, 5 inputs, 6 outputs for protocols; 5 for the host port |
| Longest wait for the shared memory | 11 cycles, always, whatever the other lanes do |

## Why these sizes?

* **Eight lanes** is enough for four protocols with both ends at the same time, and it is what fits
  into the largest tile of the competition next to the memories.
* **Own program memory per lane.** A shared one would make the lanes wait for each other, and then no
  timing would be exact.
* **One shared data memory.** One large memory block needs much less area than eight small ones. Data
  may come a few cycles later: it waits in a queue anyway.
