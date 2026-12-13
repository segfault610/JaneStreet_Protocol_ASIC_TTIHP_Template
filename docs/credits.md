# Credits and tools

## AI

The competition allows AI help and asks to describe it. This project used an AI assistant (Claude, through Claude Code) for a large
part of the work: the architecture, the RTL, the test programs, the layout settings and the text of these pages. The project
owner chose the goals and the tools, and provided the FPGA board. This is why the project puts so much weight on checks that do not
depend on the author: a second model, planted bugs, proofs, device models and a run on real hardware.

## Ideas

* The [competition post](https://blog.janestreet.com/protocol-emulator-asic-competition/) by Jane Street. It suggests to look at the next two.
* The PIO blocks of the Raspberry Pi RP2040: small processors for pins, a clock pin that changes together with the instruction.
* The PRU cores of Texas Instruments: real-time processors with a private memory.

No code of these was used. The AI assistant knew PIO and PRU from its training. No papers or data sheets were read for the architecture.

## Files from others

| File | From | License |
|---|---|---|
| `src/config.json` (changed), `src/pdn_cfg.tcl`, `librelane_plugin_sram_pdn.py`, `odb_stripes.py` | Tiny Tapeout SRAM example for IHP CMOS5L; the power stripe step is by Ken Pettit | Apache-2.0 |
| `tb/sram_model/` | behavioural models from the IHP open PDK | Apache-2.0 |

## Tools

Icarus Verilog, cocotb, Verilator, Yosys, SymbiYosys, LibreLane with OpenROAD, KLayout, Magic, Netgen, Mermaid, Intel Quartus Lite (only
for the FPGA).

## Documents that describe the protocols

This list is for further reading. These documents define the protocols, but they were **not** opened while this project was made: the programs and
the device models come from the general knowledge of the AI assistant. Comparing them with these documents is still to be done.

* USB 2.0 Specification, USB Implementers Forum, 2000: chapters 7 and 8 (signals and packets), chapter 9 (descriptors).
* Device Class Definition for HID 1.11, USB Implementers Forum, 2001: the boot keyboard.
* IEEE 802.3 (Ethernet): clause 14 (10BASE-T) and clause 3 (frames).
* CAN Specification 2.0, Robert Bosch GmbH, 1991.
* UM10204, I2C-bus specification and user manual, NXP Semiconductors.
* RP2040 Datasheet, Raspberry Pi Ltd: chapter 3 (PIO).
