# Timebase (`rtl/pg_timebase.sv`)

**Job:** give the lane a *tick* at exact moments, for example once per bit.

![Flowchart](../img/timebase.svg)

## Inputs and outputs

| Signal | Meaning |
|---|---|
| `period`, `frac` | distance between two ticks: PERIOD + FRAC/256 clock cycles |
| `phase` | distance from a sync to the next tick |
| `sync_phase`, `sync_period` | the program asks: restart now |
| `rx_edge` | the receive pin just changed |
| `tick` | 1 for one clock cycle |
| `cnt` | clock cycles left until the tick; a program reads it as `time` |

## The fraction

60 MHz divided by 115200 baud is 520.83. With 520 the error adds up bit after bit. The timebase adds
FRAC to an 8-bit counter at every tick. When that counter overflows, the next period is one cycle
longer. After 256 ticks exactly 256 x PERIOD + FRAC cycles have passed.

## Following the clock of the other side

Two devices never have exactly the same clock. A receiver must correct itself at the edges of the
signal. Set `cfg edge` to rising, falling or both, and an edge on I0 makes the next tick come PHASE
cycles later.

For UART, CAN and USB that is all: PHASE = half a bit, so the tick lands in the middle of the bit.

Ethernet uses the **Manchester code**: a 1 is "low, then high", a 0 is "high, then low". There is an
edge in the middle of every bit, and that is the good one. But between two equal bits there is an extra
edge, and following that one would be wrong.

The rule: **only the first edge after a tick counts.**

![Manchester](../img/wave_manchester.svg)

PHASE is 3/4 of a bit here. The tick lands in the first half of the next bit, just before the good edge.
The extra edge comes after the good one and before the tick, so it is ignored. One flip-flop (`blank`)
is enough for this.

## How it is tested

* `tb/unit/tb_timebase.sv`: distances for many settings, the fraction, sync, edges.
* `tb/formal/fv_timebase.sv`: a proof for **all** settings: a sync gives a tick after exactly PHASE
  cycles, ticks never stop, and only one edge per tick is used.
