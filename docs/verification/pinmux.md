# Verification plan: pin map

| | |
|---|---|
| Block | `rtl/pg_pinmux.sv`, explained in [pin map](../blocks/pinmux.md) |
| Test | `tb/unit/tb_pinmux.sv` |
| Run | `make -C tb unit-pinmux` |
| Result | pass, 3,000 random settings |

## What could go wrong?

Any of 40 lane signals can go to any of 14 pins in 4 modes, and 16 sources can go to any of 32 lane inputs. One wrong wire in this big selector is easy to miss. A pin
that drives when it should not can even cause a short circuit with another chip.

## The test setup

```mermaid
flowchart TD
  a["Random settings and<br/>random levels on all inputs"]:::out --> b["pg_pinmux"]:::work
  a --> c["Second description of the rules,<br/>written as a simple table of cases"]:::work
  b --> d{"All 14 outputs and<br/>all 32 lane inputs equal?"}:::ctl
  c --> d
  d -->|yes, 3,000 times| a
  d -->|no| f["FAIL: which pin, which mode"]:::bad
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
  classDef bad fill:#fecaca,stroke:#475569,color:#0f172a
```

## What is checked

| ID | Rule | Passes when |
|---|---|---|
| PM-1 | after reset no pin drives | all direction bits are 0 |
| PM-2 | every output shows the chosen lane pin | equal to the second description |
| PM-3 | mode *off* never drives | direction is 0 |
| PM-4 | mode *open drain* never drives a 1 | it drives only when the level is 0 |
| PM-5 | mode *inverted* | the level is the opposite |
| PM-6 | every lane input shows the chosen source | equal, after the two safety flip-flops |

3,000 settings are 42,000 checked outputs and 96,000 checked inputs.

## Not covered

* The setting values 5 to 7 for the lane pin. A lane has only five output signals, 0 to 4.
* What two flip-flops do with a signal that changes exactly at the clock edge. A simulation cannot show that. Two flip-flops are the usual solution.
