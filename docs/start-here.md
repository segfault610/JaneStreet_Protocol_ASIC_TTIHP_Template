# Start here

You know Verilog and have written a small testbench? Then this page is the right beginning.

## What is this?

A chip that can speak many protocols, because the protocols are *programs*, not circuits. After the chip
is made, a new protocol is a new text file.

## Run it in five minutes

You need Python 3.11 or 3.12 and Icarus Verilog (it is part of
[OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build)).

```
pip install -r test/requirements.txt
make -C tb unit                                   # small tests, one per block
make -C tb/system COCOTB_TEST_FILTER=uart         # the whole chip sends and receives UART
make -C tb/system COCOTB_TEST_FILTER=uart WAVES=1 # the same, and writes tb.fst
gtkwave tb/system/tb.fst                          # look at the signals
```

In GTKWave open `tb > dut > lane[0] > u_lane` and add `pc`, `instr`, `tick` and `pin_out`. You see the program
run and the pin change at the ticks.

## Read in this order

1. [Architecture](architecture.md): the big picture and the four main ideas.
2. [Timebase](blocks/timebase.md), then `rtl/pg_timebase.sv` (70 lines) and its test `tb/unit/tb_timebase.sv`.
   It is the smallest block and the heart of the design.
3. [Bit path](blocks/bitpath.md), [Lane](blocks/lane.md), [Queues](blocks/queues.md).
4. [Instruction set](isa.md) and [The programs](programs.md). Then [teach the chip a new protocol](new-protocol.md).
5. [Verification](verification.md), [Layout](physical-design.md), [FPGA](fpga.md).

## SystemVerilog in this project, for Verilog readers

| You see | It means |
|---|---|
| `logic` | use it where you would write `reg` or `wire` |
| `input wire logic` | an input. `wire` is only there because of `default_nettype none` |
| `always_ff @(posedge clk ...)` | like `always`, but the tool complains if it is not a flip-flop |
| `always_comb` | like `always @(*)`, but the tool complains if something is forgotten |
| `logic [7:0][15:0] x` | 8 words of 16 bits in one vector; `x[2]` is word 2 |
| `'0`, `'1` | all bits 0, all bits 1 |
| `pg_pkg::OP_OUT` | the constant `OP_OUT` from the package `pg_pkg` |
| `.clk,` | short for `.clk(clk),` |

## Words

| Word | Meaning |
|---|---|
| Lane | one of the eight small processors |
| Tick | the moment when an instruction marked `@t` may act |
| Queue | bytes that wait, first in, first out |
| CRC | a checksum that finds transmission errors |
| Bit stuffing | extra bits that the sender adds and the receiver removes |
| Open drain | an output that can only pull to 0; a resistor makes the 1 |
| Macro | a ready-made piece of layout, here the SRAM blocks |
| GDS | the file with the drawing of the chip, for the factory |
