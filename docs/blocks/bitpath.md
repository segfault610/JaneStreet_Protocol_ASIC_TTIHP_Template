# Bit path (`rtl/pg_bitpath.sv`)

**Job:** everything that happens to one bit between a byte and a pin. `OUT` sends a bit, `IN` receives one.

Sending:

```mermaid
flowchart LR
  tsr["TSR<br/>8 bits to send"]:::store --> pick["pick the bit:<br/>TSR, CRC, 0 or 1"]:::work --> inv["invert?"]:::work --> st["run full?<br/>send the stuffed bit first"]:::work --> nz["NRZI?<br/>0 = change the line"]:::work --> pin["P0<br/>(P1 = opposite)"]:::out
  crc["CRC register<br/>up to 32 bits"]:::store <-->|"data bits in, CRC out"| pick
  run["run counter"]:::store <--> st
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

Receiving:

```mermaid
flowchart LR
  pin["I0-I3"]:::out --> inv["invert?"]:::work --> nz["NRZI?<br/>same level = 1"]:::work --> un["run full?<br/>check and drop this bit"]:::work --> rsr["RSR<br/>last 8 bits"]:::store
  un -->|data bits| crc["CRC register"]:::store
  run["run counter"]:::store <--> un
  un -->|wrong| err["stuffing error flag"]:::bad
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
  classDef bad fill:#fecaca,stroke:#475569,color:#0f172a
```

There is no protocol in this block, only settings.

## The words

* **TSR / RSR**: transmit and receive shift register, 8 bits each.
* **CRC**: a checksum over all data bits. The receiver computes it too and compares.
* **Bit stuffing**: after some equal bits the sender inserts one extra bit, so that the line changes
  often enough. The receiver must remove it again.
* **NRZI**: a line code. A 0 is sent as a change of the line, a 1 as no change.

## Settings

| Setting | Values | Used by |
|---|---|---|
| `poly` | 32-bit CRC polynomial, mirrored | Ethernet 0xEDB88320, USB data 0xA001, USB token 0x14, CAN 0x4CD1 |
| `STUFF` length | 0 = off, or 2 to 7 | USB 6, CAN 5 |
| `STUFF_SAME` | count ones, or count equal bits | USB, HDLC: ones. CAN: equal bits |
| `NRZI` | on / off | USB |
| `MSB` | bit order | SPI, I2C, CAN |
| `DIFF` | P1 = opposite of P0 | USB, Ethernet |

## Why the CRC only shifts right

CRCs are drawn in books in two directions. Both directions give the same bits on the wire if the
polynomial is written mirrored. So one direction is enough, and half of the multiplexers disappear.
`clr crc1` fills exactly the width of the polynomial with ones: its highest 1 marks the width.

## A stuffed bit at the end

If the last data bit fills the run, one stuffed bit is still due. `out 0` sends it if there is one and
does nothing otherwise. `in 0` does the same for the receiver.

## Four bits at once

`quad` moves 4 bits over P0-P3 per tick, for QSPI memories.

## How it is tested

* `tb/unit/tb_bitpath.sv`: a sender and a receiver, 64 mixes of settings, and the published check
  values of four CRCs.
* `tb/formal/fv_bitpath.sv`: a proof that the receiver gets every bit back, for **every** polynomial,
  stuffing rule, line code and data, and that the stuffing rule always holds on the line.

The details are in the [verification plan](../verification/bitpath.md).
