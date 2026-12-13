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

## The verification plans

Each block has its own plan. All plans have the same parts: what could go wrong, the test setup, a numbered list of rules, how we know that the test itself works, and what is *not*
covered.

| Plan | Method | Rules | Result |
|---|---|---|---|
| [Timebase](verification/timebase.md) | count every clock cycle + proof | TB-1 to TB-6 | pass |
| [Bit path](verification/bitpath.md) | sender against receiver, published CRC values + proof | BP-1 to BP-7 | pass |
| [Lane](verification/lane.md) | random programs against a model + planted bugs | LN-1 to LN-7 | pass, 21 of 21 bugs found |
| [Queues](verification/queues.md) | random traffic from all sides + proof | QU-1 to QU-9 | pass |
| [Memories](verification/sram.md) | same tests on three versions | ME-1 to ME-5 | pass |
| [Pin map](verification/pinmux.md) | random settings against a second description | PM-1 to PM-6 | pass |
| [Host port](verification/host.md) | SPI controller at two speeds | HP-1 to HP-8 | pass |
| [Whole chip](verification/system.md) | models of real devices, on RTL and on gates | SY-1 to SY-11 | pass, 11 of 11 |

## The order of the steps

The fast tests come first, so a simple mistake is found in seconds and not after hours.

```mermaid
flowchart TD
  c["Change in the RTL"]:::out --> u["1. Block tests<br/>seconds"]:::work
  u --> l["2. Lockstep and planted bugs<br/>minutes"]:::work
  l --> f["3. Proofs<br/>seconds"]:::work
  f --> s["4. System tests on the RTL<br/>about 2 minutes"]:::work
  s --> g["5. Layout<br/>hours"]:::work
  g --> p["6. Tiny Tapeout precheck"]:::work
  g --> t["7. System tests on the gates<br/>about 5 minutes"]:::work
  p --> d{"All green?"}:::ctl
  t --> d
  d -->|yes| ok["Ready to submit"]:::ctl
  d -->|no| c
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

This is the order on a PC. GitHub checks every push with code again: steps 1 to 4 in the `test` action, steps 5 to 7 in the `gds` action. Both start at the same time.

**A step passes only if** the simulator finishes, the testbench itself says PASS, and no check failed. A test that stops early counts as failed.

## All methods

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

The models of the devices share no code with the chip programs, so a slip in one of them shows up as a difference. But the same AI
assistant wrote both from its general knowledge of the protocols. The specifications were not opened for this project. A protocol rule
that it remembers wrongly could be in both.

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
* The programs and the device models have not been compared with the protocol specifications line by line.
* Real silicon: input and output delays of the Tiny Tapeout multiplexer are assumed, not measured.
