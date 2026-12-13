# Verification plan: timebase

| | |
|---|---|
| Block | `rtl/pg_timebase.sv`, explained in [timebase](../blocks/timebase.md) |
| Tests | `tb/unit/tb_timebase.sv`, proof `tb/formal/fv_timebase.sv` |
| Run | `make -C tb unit-timebase` and `make -C tb formal` |
| Result | all pass |

## What could go wrong?

Every protocol gets its timing from this block. A tick that is one clock cycle early or late adds up bit after bit, until a
byte is read wrong. So the plan counts clock cycles and accepts no difference at all.

## The test setup

```mermaid
flowchart LR
  set["Settings<br/>period, frac, phase"]:::out --> dut["pg_timebase"]:::work
  ev["Events at random moments<br/>sync, edge on the pin"]:::out --> dut
  dut -->|tick| cnt["Count the clock cycles<br/>between two ticks"]:::store
  set --> calc["Calculate the<br/>expected number"]:::work
  cnt --> cmp{"Equal?"}:::ctl
  calc --> cmp
  cmp -->|no| f["FAIL, with both numbers"]:::bad
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
  classDef bad fill:#fecaca,stroke:#475569,color:#0f172a
```

## What is checked

| ID | Rule | How we test it | Passes when |
|---|---|---|---|
| TB-1 | a tick comes every PERIOD cycles | every period from 1 to 39 | the distance is exact |
| TB-2 | FRAC adds 1/256 cycles | 6 random pairs of period and frac, 256 ticks each | 256 ticks take exactly 256 x PERIOD + FRAC cycles |
| TB-3 | after a sync the next tick comes PHASE (or PERIOD) cycles later | 200 syncs at random moments | the distance is exact |
| TB-4 | only the first edge after a tick counts | 200 times: one edge, then a second one at a random moment | the second edge changes nothing |
| TB-5 | TB-3 and TB-4 for **every** setting and every order of events | proof | the solver finds no counterexample |
| TB-6 | ticks never stop: the next one is at most PERIOD + 1 cycles away | proof | the solver finds no counterexample |

## Why a test and a proof?

The test is easy to read, but it only tries some numbers. The proof covers all 65,534 periods and phases from 2 up, all fractions, and events in any
order, for unlimited time. How it works:

```mermaid
flowchart TD
  a["The solver may choose<br/>all settings and all events"]:::out --> b["First cycles after reset:<br/>is every rule true?"]:::work
  b -->|yes| c["Any state where the rules are true:<br/>are they still true one cycle later?"]:::work
  c -->|yes| d["Proved, for unlimited time"]:::ctl
  b -->|no| e["The solver shows the exact steps<br/>that break the rule"]:::bad
  c -->|no| e
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
  classDef bad fill:#fecaca,stroke:#475569,color:#0f172a
```

## Would the tests notice a bug?

Yes, we tried. Four bugs are planted in this block by the [mutation check](lane.md#would-the-tests-notice-a-bug), and all four are found. With the first one
(every edge counts) the proof fails too.

## Not covered

* PERIOD = 1 is in the test (TB-1), but not in the proof. PERIOD = 0 and PHASE below 2 make no sense and are not tested.
* The exact sum with FRAC (TB-2) is tested, not proved.
