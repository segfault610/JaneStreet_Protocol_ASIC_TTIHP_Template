# Verification plan: lane

| | |
|---|---|
| Block | `rtl/pg_lane.sv` with timebase and bit path inside, explained in [lane](../blocks/lane.md) |
| Tests | `tb/lane/tb_lane.sv`, `tb/lane/gen_vectors.py`, `tb/lane/mutate.py`, model `tools/pgsim.py` |
| Run | `make -C tb lane` and `python3 tb/lane/mutate.py` |
| Result | 200 programs, 160,000 clock cycles, no difference. 21 of 21 planted bugs found |

## What could go wrong?

A processor has too many combinations to think of them all: every instruction, with every flag, while it waits, while a tick comes, while a queue is empty.
So we do not write single cases. We let random programs run, and a second description of the lane says what must happen.

## The test setup: lockstep

The model is written in Python from the [instruction set page](../isa.md), not from the RTL. RTL and model run the same program with the same
inputs, and everything is compared in **every clock cycle**.

```mermaid
flowchart LR
  rnd["Random program<br/>+ random pins, queues, events<br/>(gen_vectors.py)"]:::out --> model["Model in Python<br/>(pgsim.py)"]:::work
  model --> file["vectors.txt<br/>one line per clock cycle:<br/>inputs and expected values"]:::store
  file -->|inputs| rtl["RTL<br/>pg_lane"]:::work
  file -->|expected values| cmp{"Equal in<br/>this cycle?"}:::ctl
  rtl --> cmp
  cmp -->|no| f["FAIL: program, address,<br/>instruction, both values"]:::bad
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
  classDef bad fill:#fecaca,stroke:#475569,color:#0f172a
```

## What is checked

| ID | Rule | What is compared in every cycle |
|---|---|---|
| LN-1 | each instruction changes the right registers | r0-r3, TSR, RSR, CRC, flags z c f, stuffing error |
| LN-2 | each instruction takes the right time, also when it waits | the address of the instruction (PC) |
| LN-3 | pins change in the right cycle | P0-P3, CK, directions |
| LN-4 | queues and memory are used correctly | pull, push and its byte, memory request, address, data |
| LN-5 | deadlines and errors are reported | MISSED, HALTED, ILLEGAL |
| LN-6 | events and interrupts | event set, event clear, interrupt |
| LN-7 | `idle` is right | the counter of quiet ticks |

## Does the random test reach everything?

We counted once, on the 200 programs of the normal run (33,094 finished instructions):

| Question | Answer |
|---|---|
| Was every operation (0 to 14) executed? | yes; the rarest is `call` with 389 |
| The unused operation 15? | yes, it stops the lane and sets ILLEGAL as it should |
| Every jump condition, taken **and** not taken? | yes, all 15; the rarest case happened 10 times |
| Every arithmetic operation between registers? | yes, all 8, at least 254 times each |
| Every kind of `wait`? | yes |

The programs are made so that they do not get stuck: instructions that stop the lane are rare, and waiting often has a timeout.

## Would the tests notice a bug?

A test that always says PASS is worthless. So `mutate.py` tests the test. It puts one small, realistic bug into the RTL, runs the lockstep test, and
expects it to fail.

```mermaid
flowchart TD
  a["Correct RTL: must pass"]:::work --> b["Copy the RTL and<br/>plant bug number n"]:::work
  b --> c["Run the lockstep test"]:::work
  c --> d{"Did it fail?"}:::ctl
  d -->|yes| e["Bug caught"]:::ctl
  d -->|no| f["Bug MISSED:<br/>the test must be improved"]:::bad
  e --> g{"All 21 done?"}:::ctl
  f --> g
  g -->|no| b
  g -->|yes| h["Report: 21 of 21 caught"]:::store
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef bad fill:#fecaca,stroke:#475569,color:#0f172a
```

| Where | Bugs | Example |
|---|---|---|
| timebase | 4 | every edge restarts the timebase, not only the first one |
| bit path | 6 | the CRC takes the stuffed bit instead of the data bit |
| lane | 11 | `call` saves the wrong return address |

## Another seed

`make -C tb lane SEED=5 PROGRAMS=1000` runs 1000 other programs. The same seed always gives the same programs, so a failure can be repeated.

## Not covered

* The model and the RTL were made in the same project. A wrong idea about a *protocol* would be in both. The [whole chip tests](system.md) look for that, within [their limits](system.md#not-covered).
* The count of instructions above was done by hand once. It is not part of the automatic run.
