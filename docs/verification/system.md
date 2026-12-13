# Verification plan: whole chip

| | |
|---|---|
| Block | `rtl/tt_um_segfault610_polyglot.sv`, everything together, with the real programs from `programs/` |
| Tests | `tb/system/test_protocols.py`, `tb/system/test_advanced.py` |
| Run | `make -C tb/system`, one test: `make -C tb/system COCOTB_TEST_FILTER=uart` |
| Result | 11 of 11 pass on the RTL, on the RTL with the factory's SRAM models, and on the gates after layout |

## What could go wrong?

Each block can be right and the chip still useless: a wrong wire between blocks, a program that is too slow, or a protocol that we understood wrong. So the last step asks only one question:
**does a real device understand this chip?**

## The test setup

The testbench plays two roles at once. It is the computer that loads the programs, and it is the device at the other end of the cable. The device models
share no code with the chip programs. Both were written by the same AI assistant from its general knowledge of the protocols, not with the specifications open.

```mermaid
flowchart LR
  subgraph py["Testbench in Python (cocotb)"]
    drv["Computer<br/>the normal driver, polyglot.py"]:::out
    dev["Device model<br/>UART, I2C memory, USB host, ..."]:::out
    cmp{"Data sent =<br/>data received?"}:::ctl
  end
  chip["The chip,<br/>RTL or gates"]:::work
  drv <-->|SPI| chip
  chip <-->|"pins, as real wires<br/>with pull-up resistors"| dev
  drv --> cmp
  dev --> cmp
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

## The flow of every test

```mermaid
flowchart TD
  a["Reset the chip"]:::work --> b["Assemble the program<br/>and load it into a lane"]:::work
  b --> c["Connect the lane to pins,<br/>start it"]:::work
  c --> d["Send random data through<br/>the chip and the device model"]:::work
  d --> e["The model checks times,<br/>checksums and order of the bits"]:::ctl
  e --> f["Compare all bytes"]:::ctl
  f --> g["Make a mistake on purpose<br/>(where the protocol has error checks)"]:::bad
  g --> h["The chip must notice it"]:::ctl
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef bad fill:#fecaca,stroke:#475569,color:#0f172a
```

## What is checked

| ID | Test | Normal use | Mistakes and limits |
|---|---|---|---|
| SY-1 | `host_port` | registers, 256 instructions, 300 bytes of data memory | - |
| SY-2 | `uart` | 14 bytes in both directions at once, 1 Mbaud | the other side is 2 % too slow; no deadline missed |
| SY-3 | `spi` | all 4 modes, 5 MHz, 1 and 5 bytes | - |
| SY-4 | `i2c` | write 5 bytes to a memory, read 3 back | the memory holds the clock; nobody at the address |
| SY-5 | `ws2812` | 24 bytes | every pulse is 400 or 800 ns, within 20 ns |
| SY-6 | `ethernet_tx` | frames with 46 and 70 bytes of data | preamble, CRC-32 and end pulse are checked; no deadline missed |
| SY-7 | `ethernet_rx` | frames of 64 bytes | clock 0.5 % too fast and too slow with 4 ns jitter; a broken frame |
| SY-8 | `can_bus` | send 3 and receive 4 messages, 500 kbit/s | no acknowledge; another sender wins; wrong CRC |
| SY-9 | `spi_target` | the chip is the device, 3 MHz | the second transfer is longer than the prepared answer |
| SY-10 | `i2c_chip_to_chip` | one lane is the controller, one the memory; the computer sees the same data | nobody at the address |
| SY-11 | `usb_keyboard` | reset, address, descriptors, 2 keys | broken packet gets no answer; a packet without acknowledge is sent again |

The data is random and new in every run. The log shows the seed; `COCOTB_RANDOM_SEED=<seed>` repeats a run.

## From RTL to gates to hardware

```mermaid
flowchart LR
  a["RTL"]:::work -->|11 tests| b["RTL with the<br/>factory's SRAM models"]:::work
  b -->|11 tests| c["Gates after layout"]:::work
  c --> d["Chip"]:::out
  a -->|same RTL| e["FPGA, 60 MHz<br/>lanes talk to each other"]:::work
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

| Step | What it adds |
|---|---|
| gates after layout | finds flip-flops without reset (they start as "unknown"), and mistakes of the synthesis tool |
| FPGA | real hardware and much more data: 624,410 bytes in three tests without an error, one of the tests with all 8 lanes busy, see [FPGA](../fpga.md) |

The FPGA image was built before the last small change of `rtl/pg_lane.sv` (a shorter path to the registers). A tool proved that the lane before and after that change is
equal, and all simulations were run again.

## Not covered

* No real device was connected yet.
* A protocol rule that was remembered wrongly could be in the program and in the device model, and then the test would still pass. Only the specifications or a real
  device can find such a mistake.
* USB and WS2812 were not run on the FPGA.
* The gate-level simulation has no delays. Speed is checked by the timing analysis, see [layout](../physical-design.md).
