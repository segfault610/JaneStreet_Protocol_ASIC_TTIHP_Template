# Verification plan: bit path

| | |
|---|---|
| Block | `rtl/pg_bitpath.sv`, explained in [bit path](../blocks/bitpath.md) |
| Tests | `tb/unit/tb_bitpath.sv`, proof `tb/formal/fv_bitpath.sv` |
| Run | `make -C tb unit-bitpath` and `make -C tb formal` |
| Result | all pass |

## What could go wrong?

This block has many settings that work together: CRC polynomial, stuffing rule, line code, bit order. One mix could be broken while all others work.
A second danger: if sender and receiver have the *same* mistake, they still understand each other. So the plan also looks at the line between them and
compares with numbers from outside this project.

## The test setup

Two copies of the block are connected like two chips.

```mermaid
flowchart LR
  data["Random bytes,<br/>many 00 and FF"]:::out --> tx["pg_bitpath<br/>as sender"]:::work
  tx -->|line| rx["pg_bitpath<br/>as receiver"]:::work
  tx -->|line| watch["Watch the line:<br/>too many equal bits?"]:::ctl
  rx --> cmp{"Same bytes?<br/>Same CRC?"}:::ctl
  data --> cmp
  pub["Published CRC values<br/>for the text 123456789"]:::out --> cmp
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

## What is checked

| ID | Rule | How we test it | Passes when |
|---|---|---|---|
| BP-1 | the CRC is the one from the standards | the text "123456789" with the settings of Ethernet, USB, MODBUS and CAN | sender and receiver show the published value |
| BP-2 | every byte arrives | 64 mixes of settings, 60 bytes each | received = sent |
| BP-3 | the stuffing rule holds on the line | the testbench counts equal bits on the line itself | never more than allowed |
| BP-4 | the test really uses stuffing | count the stuffed bits | at least 100 (it was 3,516) |
| BP-5 | a wrong stuffed bit is noticed | seven ones where a zero must follow after six | the error flag is on |
| BP-6 | no false alarm | all of BP-2 | the error flag stays off |
| BP-7 | BP-2, BP-3 and BP-6 for **every** polynomial, setting and data | proof | the solver finds no counterexample |

## The flow for one byte

```mermaid
flowchart TD
  a["Load a byte into the sender"]:::work --> b{"Stuffed bit due?"}:::ctl
  b -->|yes| c["Send it, do not count it"]:::work
  b -->|no| d["Send a data bit, count it"]:::work
  c --> e["Check the line, then the<br/>receiver takes the bit"]:::ctl
  d --> e
  e --> f{"8 data bits done?"}:::ctl
  f -->|no| b
  f -->|yes| g["Compare the received byte"]:::ctl
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
```

## Would the tests notice a bug?

Six of the 21 planted bugs of the [mutation check](lane.md#would-the-tests-notice-a-bug) are in this block, and all six are found. With the first one (a stuffed bit with
the wrong value) the proof fails too.

## Not covered here

* The modes `raw`, `inv` and `quad` and loading the CRC by program. The [lane test](lane.md) uses them.
* A stuffing length of 1. It is not a useful rule.
