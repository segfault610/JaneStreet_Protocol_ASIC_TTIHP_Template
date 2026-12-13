# Pin map (`rtl/pg_pinmux.sv`)

**Job:** connect any lane to any pin.

Output, one per chip pin (14 times):

```mermaid
flowchart LR
  lo["all lane pins<br/>8 x (P0-P3, CK)"]:::out --> sel["choose lane and pin"]:::work --> mode["mode: off, normal,<br/>open drain, inverted"]:::work --> pad["uio0-7, uo2-7"]:::out
  cfg["OUT_CFG byte"]:::store -.-> sel
  cfg -.-> mode
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

Input, one per lane input (32 times):

```mermaid
flowchart LR
  pi["uio0-7, ui3-7,<br/>uo2, uo3"]:::out --> sync["two flip-flops<br/>(safe sampling)"]:::store --> s2["choose 1 of 16"]:::work --> li["I0-I3 of a lane"]:::out
  c2["IN_CFG, 4 bits"]:::store -.-> s2
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

## Outputs

One byte per pin: `[7:6]` mode, `[5:3]` lane, `[2:0]` lane pin (0-3 = P0-P3, 4 = CK).

| Mode | What the pin does | Example |
|---|---|---|
| 0 off | nothing | after reset, all pins |
| 1 normal | 0 and 1 | SPI, UART |
| 2 open drain | pulls to 0, lets go for 1 | I2C, CAN without a transceiver |
| 3 inverted | 1 and 0 | inverted UART |

The `uo` pins of Tiny Tapeout can not let go. There, a released pin shows a 1, as a pull-up resistor would.

## Inputs

Four bits per lane input choose the source:

| Number | Source |
|---|---|
| 0-7 | uio0 - uio7 |
| 8-12 | ui3 - ui7 |
| 13, 14 | uo2, uo3: listen to another lane with no wire outside |
| 15 | always 1 |

Signals from outside can change at any moment, also exactly when a flip-flop samples them. Two flip-flops
in a row make this safe. They delay every input by two cycles, which programs must know: a lane sees an
edge 2 to 3 cycles after it happened.

## How it is tested

`tb/unit/tb_pinmux.sv`: 3000 random settings, compared with a second description of the rules.

The details are in the [verification plan](../verification/pinmux.md).
