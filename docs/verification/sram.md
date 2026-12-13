# Verification plan: memories

| | |
|---|---|
| Block | `rtl/pg_sram.sv` with `pg_imem` and `pg_dmem`, explained in [memories](../blocks/sram.md) |
| Tests | no testbench of its own: the 11 tests of the [whole chip](system.md) run on three versions of the memory |
| Run | `make -C tb/system` and `make -C tb/system MACROS=1` |
| Result | all pass with all versions |

## What could go wrong?

The block has almost no logic. The danger is a **difference**: the FPGA and the fast simulation use a plain array, the chip uses the SRAM blocks of the factory. If the two
behave differently, all other tests would pass and the chip would still fail. So the same tests run with each version.

```mermaid
flowchart TD
  t["The same 11 system tests"]:::work
  t --> a["Plain array<br/>(RTL)"]:::store
  t --> b["SRAM model of the factory<br/>(RTL, MACROS=1)"]:::store
  t --> c["SRAM model of the factory<br/>(gates after layout)"]:::store
  a --> r{"All pass?"}:::ctl
  b --> r
  c --> r
  r -->|yes| ok["The versions behave the same<br/>in everything the chip does"]:::ctl
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
```

## What is checked

| ID | Rule | How we test it | Passes when |
|---|---|---|---|
| ME-1 | program memory keeps all 256 instructions | `host_port`: 256 random words into lane 3, read back | equal |
| ME-2 | the two bytes of an instruction do not disturb each other | ME-1 writes one byte at a time | equal |
| ME-3 | data memory keeps its bytes, even and odd addresses | `host_port`: 300 random bytes from address 0x123 | equal |
| ME-4 | data comes one cycle later, as the lanes expect | every program that runs | the protocol works |
| ME-5 | the layout contains the right memories | LVS compares layout and netlist | "Circuits match uniquely" |

## Not covered

* Not every address of the data memory is written and read in simulation. A broken address line inside the SRAM would be a fault of the factory's block, not of this RTL.
* The models have no real delays. The timing of the SRAM is checked by the timing analysis, see [layout](../physical-design.md).
