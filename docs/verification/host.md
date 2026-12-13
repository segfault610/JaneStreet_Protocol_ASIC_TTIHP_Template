# Verification plan: host port

| | |
|---|---|
| Block | `rtl/pg_host.sv`, explained in [host port](../blocks/host.md) |
| Test | `tb/unit/tb_host.sv` |
| Run | `make -C tb unit-host` |
| Result | pass at both speeds |

## What could go wrong?

This is the only door into the chip. If it fails, no program can be loaded and nothing else can be used. The SPI clock of the computer also has no fixed relation to the chip clock.
So the plan tests every kind of access at two speeds, and also a computer that behaves badly.

## The test setup

```mermaid
flowchart LR
  spi["SPI controller<br/>in the testbench"]:::out <-->|"SCK, CS_n,<br/>MOSI, MISO"| dut["pg_host"]:::work
  dut <--> pm["Model: 8 program memories"]:::store
  dut <--> q["Model: queues and data memory,<br/>answer after about 10 cycles"]:::store
  lane["Signals of the lanes<br/>(fixed values)"]:::out --> dut
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

## The flow

```mermaid
flowchart TD
  a["Speed 1: slow, not a multiple<br/>of the chip clock"]:::out --> r["Read all status registers"]:::work
  r --> w["Write registers,<br/>one by one and 14 in a row"]:::work
  w --> i["Interrupt: masked,<br/>allowed, cleared"]:::work
  i --> p["Program memory: 40 words"]:::work
  p --> m["Data memory: 16 bytes<br/>over a page border"]:::work
  m --> q["Queues: level, read,<br/>push, empty"]:::work
  q --> b["Stop in the middle of a byte,<br/>then read the ID again"]:::bad
  b --> s{"Both speeds done?"}:::ctl
  s -->|no| f["Speed 2: the fastest allowed,<br/>a quarter of the chip clock"]:::out
  f --> r
  s -->|yes| ok["PASS if nothing was wrong"]:::ctl
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
  classDef bad fill:#fecaca,stroke:#475569,color:#0f172a
```

## What is checked

| ID | Rule | Passes when |
|---|---|---|
| HP-1 | status registers show the state of the lanes | 8 registers have the expected value |
| HP-2 | the address counts up by itself | 14 registers in one transfer are right |
| HP-3 | an interrupt only comes when allowed, and can be cleared | the interrupt pin is right in all three cases |
| HP-4 | programs can be written and read back | 40 words are equal |
| HP-5 | data memory works over a page border | 16 bytes are equal |
| HP-6 | queue level, read, push and empty | right level, right bytes, exactly 3 pushes, 1 empty command |
| HP-7 | a transfer that was broken off does no harm | the next transfer reads the right ID |
| HP-8 | PC of a running lane can be read, a stopped lane shows 0 | both values are right |

All tests of the whole chip use this block too, with an SPI clock of 12.5 MHz that does not fit to the chip clock.

## Not covered

* An SPI clock faster than a quarter of the chip clock. It is not allowed.
* The registers ROUTE are used by the bridge test on the [FPGA](../fpga.md), not by this test.
