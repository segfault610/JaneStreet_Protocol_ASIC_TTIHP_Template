# Memories (`rtl/pg_sram.sv`)

**Job:** hide where the memory comes from.

```mermaid
flowchart LR
  user["lane or queues<br/>address, data, write?"]:::out --> wrap["pg_imem / pg_dmem<br/>one wrapper, two versions"]:::work
  wrap -->|normal| a["Chip: IHP SRAM macro<br/>(ready-made block)"]:::store
  wrap -->|PG_GENERIC_SRAM defined| b["FPGA and fast simulation:<br/>plain Verilog array"]:::store
  wrap -->|"data, one cycle later"| user
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

| Wrapper | Size | SRAM block of the IHP process | How many |
|---|---|---|---|
| `pg_imem` | 256 x 16 | `RM_IHPSG13_1P_256x16_c2_bm_bist` | 8, one per lane |
| `pg_dmem` | 2048 x 8 | `RM_IHPSG13_1P_1024x16_c2_bm_bist` | 1 |

An SRAM block is a ready-made layout from the factory. One bit needs 7 to 10 times less area than a
flip-flop. The price: one address per clock cycle, and the data comes one cycle later.

* `pg_dmem`: the block is 16 bits wide, but we need bytes. Address bit 0 picks the half. For writing, the
  block has a mask that protects the other half.
* `pg_imem`: the computer writes one byte at a time, with the same kind of mask. So only 8 data wires
  cross the chip instead of 16.

`rtl/sram_bb.v` tells the synthesis tool the pins of the blocks, nothing more ("black box").

## How it is tested

The system tests run in two versions: with the plain array (`make`) and with the factory's own model of
the blocks (`make MACROS=1`). The gate-level tests use the factory's model too.

The details are in the [verification plan](../verification/sram.md).
