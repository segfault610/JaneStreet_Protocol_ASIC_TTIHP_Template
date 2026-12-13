# Polyglot: a chip that learns protocols

Polyglot is an entry for the [Jane Street x Tiny Tapeout protocol emulator competition](https://blog.janestreet.com/protocol-emulator-asic-competition/).
It speaks UART, SPI, I2C, CAN, USB and Ethernet. **None of them is built into the chip.** Each protocol is a small text file that is loaded after
power-up. A protocol that nobody asked for yet needs a new text file, not a new chip.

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

Eight tiny processors, called lanes, run one program each. An instruction can wait for an exact clock cycle, so the pins change
exactly on time. New here? Read [Start here](docs/start-here.md).

## The finished layout

[![Layout of the chip: eight program memories at the top and bottom edge, the data memory at the bottom right, logic in between](docs/layout.jpg)](https://segfault610.github.io/JaneStreet_Protocol_ASIC_TTIHP_Template/)

This is the real drawing of the chip, 1.72 x 0.71 mm, made by the `gds` action. The eight small blocks at the edges are the program memories of the lanes. The large block at the bottom right is the
data memory. Everything in between is logic.

**[Open it in the 3D viewer](https://segfault610.github.io/JaneStreet_Protocol_ASIC_TTIHP_Template/)**, or [download the layout](https://segfault610.github.io/JaneStreet_Protocol_ASIC_TTIHP_Template/tinytapeout.oas) (OASIS format, opens in KLayout). [How it was made](docs/physical-design.md)

## What it can do

| Protocol | Programs | Speed | Simulation | FPGA |
|---|---|---|---|---|
| UART | send, receive | up to 3 Mbaud | yes | yes |
| SPI | controller (modes 0-3), device | 5 MHz, 3 MHz | yes | yes |
| I2C | controller, memory device | 375 kHz | yes | yes |
| CAN 2.0A | send, receive | 500 kbit/s | yes | yes |
| USB low speed | device (a keyboard) | 1.5 Mbit/s | yes | no |
| Ethernet 10BASE-T | send, receive | 10 Mbit/s | yes | yes |
| WS2812 LEDs | send | 833 kbit/s | yes | no |

"FPGA" means: on real hardware at 60 MHz, with lanes talking to each other. No external device has been connected yet.

This is a whole UART transmitter:

```
next:   pull tsr             ; wait for a byte from the computer
        pin  p0=0 @t         ; start bit      (@t = exactly at the next tick)
        out  8 @t            ; 8 data bits, lowest first
        pin  p0=1 @t         ; stop bit
        jmp  next
```

## Why it is different

* **Deadlines.** `@t` waits for the tick. If a program is too slow, the chip reports it. A timing mistake can not hide.
* **One simple rule recovers every clock**, from UART to the Manchester code of Ethernet: only the first edge after a tick counts.
* **CRC, bit stuffing and line codes are settings**, not fixed protocols. So a lane answers USB requests alone, without a fast processor next to it.
* **Lanes work together.** Two programs make a bridge between two protocols, with no computer involved.

[More about these ideas](docs/architecture.md#four-ideas-that-make-it-different)

## Try it

```
pip install -r test/requirements.txt            # Python 3.11 or 3.12, and Icarus Verilog
make -C tb unit                                 # one test per block
make -C tb/system COCOTB_TEST_FILTER=uart       # the whole chip speaks UART
python3 tools/pgasm.py programs/uart_tx.pga     # assemble a program
```

## Documentation

| Page | What is in it |
|---|---|
| [Start here](docs/start-here.md) | first steps, SystemVerilog for Verilog readers, word list |
| [Architecture](docs/architecture.md) | the big picture and the main ideas |
| Blocks | [timebase](docs/blocks/timebase.md), [bit path](docs/blocks/bitpath.md), [lane](docs/blocks/lane.md), [queues](docs/blocks/queues.md), [memories](docs/blocks/sram.md), [pin map](docs/blocks/pinmux.md), [host port](docs/blocks/host.md), [top level](docs/blocks/top.md) |
| [Instruction set](docs/isa.md) | every instruction and its encoding |
| [**New protocol**](docs/new-protocol.md) | teach the chip a protocol of your own, step by step |
| [Programs](docs/programs.md) | the protocols that are there already |
| [Verification](docs/verification.md) | how it is tested, and what is not tested |
| Verification plans | [timebase](docs/verification/timebase.md), [bit path](docs/verification/bitpath.md), [lane](docs/verification/lane.md), [queues](docs/verification/queues.md), [memories](docs/verification/sram.md), [pin map](docs/verification/pinmux.md), [host port](docs/verification/host.md), [whole chip](docs/verification/system.md) |
| [Layout](docs/physical-design.md) | from RTL to the drawing of the chip |
| [FPGA](docs/fpga.md) | the prototype on real hardware |
| [Credits](docs/credits.md) | AI use, files from others, tools |

## Folders

| Folder | Content |
|---|---|
| `rtl` | the chip, in SystemVerilog |
| `programs` | protocol programs |
| `tools` | assembler, host driver, reference model |
| `tb` | tests: `unit`, `lane`, `formal`, `system` |
| `fpga` | FPGA prototype |
| `src` | layout settings |
| `docs` | documentation |

License: Apache-2.0
