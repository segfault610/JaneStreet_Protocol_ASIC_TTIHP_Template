# Verification

The question is always: how do we know that a test would notice a mistake? So there are several kinds of tests
that work in different ways.

```mermaid
flowchart BT
  u["Block tests<br/>tb/unit, one per block"]:::work --> s["System tests<br/>11 tests with models<br/>of real devices"]:::work
  l["Lockstep<br/>random programs,<br/>RTL = model in every cycle"]:::work --> s
  f["Proofs<br/>for all inputs"]:::ctl --> s
  m["Mutation check<br/>21 planted bugs,<br/>all must be found"]:::ctl -.->|tests the test| l
  s --> g["Gate level<br/>same system tests on<br/>the netlist of the layout"]:::work
  s --> h["FPGA<br/>real hardware, 60 MHz"]:::work
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
```

| What | How | Run it |
|---|---|---|
| Block tests | one self-checking testbench per block, plain SystemVerilog | `make -C tb unit` |
| Lockstep | random programs on the RTL and on a Python model; all registers compared in every cycle | `make -C tb lane` |
| Mutation check | 21 bugs are put into the RTL, one at a time; the lockstep test must find each one | `python3 tb/lane/mutate.py` |
| Proofs | the solver checks **all** inputs, not only the ones we thought of | `make -C tb formal` |
| System tests | the whole chip against models of real devices | `make -C tb system` |
| Gate level | the same 11 system tests on the gates after layout, all pass | GitHub action, or `GATES=yes make -C tb/system` |
| FPGA | all lanes at 60 MHz on real hardware | [FPGA](fpga.md) |

## System tests

The models of the devices are written from the protocol documents. They share no code with the chip programs, so a
misunderstanding would show up as a difference.

| Test | Checks |
|---|---|
| host_port | registers, program memory, data memory |
| uart | both directions at once at 1 Mbaud, sender clock 2 % wrong |
| spi | all four modes at 5 MHz |
| i2c | a memory device that stretches the clock; a missing device |
| ws2812 | the length of every pulse |
| ethernet_tx | preamble, Manchester code, CRC-32, end pulse |
| ethernet_rx | exact clock, clock 0.5 % wrong with 4 ns jitter, a frame with an error |
| can_bus | send, no acknowledge, lost arbitration, receive, wrong CRC |
| spi_target | two transfers, the second one without prepared data |
| i2c_chip_to_chip | one lane reads and writes the memory that another lane plays |
| usb_keyboard | reset, address, descriptors, key presses, broken packet, repeated packet |

## Proofs

* **Timebase:** after a sync the tick comes after exactly PHASE cycles. Ticks never stop. Between two ticks only one edge is used.
* **Bit path:** a receiver connected to a sender gets every bit back, both CRCs are equal, and the stuffing rule
  holds on the line. For every polynomial, every stuffing length, with and without NRZI.

Both are proofs for unlimited time (induction).

* **Queues** (a version with 4 lanes and queues of 4 bytes): a lane waits at most one round + 2 cycles for the memory; no queue
  overflows; every byte arrives in order; a lane that is told "not empty" really gets a byte. This one checks every possible
  behaviour of the first 24 clock cycles, not unlimited time.

We also put bugs into all three blocks to test the proofs. They failed, as they should.

## Bugs that the tests found

| Found by | Bug |
|---|---|
| writing the Python model | `clr path+flags` read I0 inverted: it used a bit of the argument that means something else there |
| USB test | the program loaded only half of a pointer, so every second packet came from a wrong address |
| Ethernet receive test | the loop was one instruction too long when the line clock was fast |
| FPGA | a slow computer could not fill the queue as fast as Ethernet empties it. Now a frame starts on an event flag, when the data is complete |
| queue test | none in the RTL, two in the testbench itself |

## What is not tested

* No lane has been connected to a real device (a PC's USB port, an Ethernet switch, ...). The FPGA tests connect lanes to each other.
* Real silicon: input and output delays of the Tiny Tapeout multiplexer are assumed, not measured.
