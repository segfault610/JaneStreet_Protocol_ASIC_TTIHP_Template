# Verification plan: queues

| | |
|---|---|
| Block | `rtl/pg_queues.sv`, explained in [queues](../blocks/queues.md) |
| Tests | `tb/unit/tb_queues.sv`, proof `tb/formal/fv_queues.sv` |
| Run | `make -C tb unit-queues` and `make -C tb formal` |
| Result | all pass, longest wait 11 cycles |

## What could go wrong?

Eight lanes and the computer share one memory that can do one thing per cycle. Possible mistakes: a byte is lost, comes twice, goes to the wrong lane, or one
user waits too long. Such mistakes only appear when everybody is busy at the same moment. So the plan is: random traffic from all sides at once.

## The test setup

The testbench keeps its own copy of all 16 queues and compares every byte that comes out.

```mermaid
flowchart LR
  host["Random computer<br/>6,000 tries to send or read"]:::out <--> dut["pg_queues"]:::work
  lanes["8 random lanes<br/>pull and push"]:::out <--> dut
  host --> copy["Own copy of<br/>all 16 queues"]:::store
  lanes --> copy
  copy --> cmp{"Same byte,<br/>same order?"}:::ctl
  dut --> cmp
  dut --> t["Stopwatch:<br/>longest wait"]:::ctl
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

## What is checked

| ID | Rule | How we test it | Passes when |
|---|---|---|---|
| QU-1 | bytes from the computer reach the right lane, in order | random traffic, 3,026 bytes pulled | equal to the own copy |
| QU-2 | bytes from a lane reach the computer, in order | 4,003 pushed, 2,973 read back and compared | equal to the own copy |
| QU-3 | "not empty" is never a lie | a stopwatch per lane | a byte comes in less than 24 cycles |
| QU-4 | the fill levels are right | stop the traffic, compare all 16 levels | equal to the own copy |
| QU-5 | emptying works | empty all queues at once | all are empty |
| QU-6 | lanes can read and write the memory | 300 writes and 300 reads while the computer is busy all the time | every byte is right |
| QU-7 | nobody waits too long | measure every access of QU-6 | at most 12 cycles (it was 11) |
| QU-8 | the limit for waiting, for every possible traffic | proof | one round + 2 cycles |
| QU-9 | no queue overflows; order is right; QU-3 | proof | the solver finds no counterexample |

## How the proof follows a byte

It is impossible to check all streams of bytes one by one. The trick: the solver picks **any one** byte of the stream and marks it. If the marked byte always arrives
unchanged and at its place, all bytes do.

```mermaid
flowchart LR
  a["Solver picks a number n"]:::out --> b["Byte number n goes in:<br/>remember its value"]:::store
  b --> c["Any traffic<br/>from all sides"]:::work
  c --> d{"Byte number n comes out:<br/>same value?"}:::ctl
  d -->|never different| e["Rule holds"]:::ctl
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

## Limits of the proof

| Limit | Why it is acceptable |
|---|---|
| 4 lanes and queues of 4 bytes instead of 8 and 128 | it is the same RTL with smaller numbers; the small size makes "full" and "empty" happen quickly |
| the first 24 clock cycles after reset, not unlimited time | enough for several full rounds of 5 cycles |
| the marked byte goes from the computer to lane 0 | the other direction is checked by QU-2 |

## Not covered here

* `ROUTE` (a lane pulls from the queue of another lane) stays off in this test. The bridge test on the [FPGA](../fpga.md) uses it: 219,480 bytes without an
  error. The same test also runs in simulation: `make -C fpga/sim`.
