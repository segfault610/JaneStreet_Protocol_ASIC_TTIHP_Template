# Queues (`rtl/pg_queues.sv`)

**Job:** hold the bytes that wait between the computer and the lanes.

```mermaid
flowchart LR
  wheel["Slot counter<br/>lane 0 to 7, host, lane 0 ..."]:::ctl
  hold["each lane: 1 byte<br/>to store (PUSH)"]:::store
  mem["each lane:<br/>LD / ST request"]:::work
  host["Host port<br/>read, write"]:::out
  ptr["Read and write pointers<br/>of 16 queues"]:::store
  pick["What does this slot need?<br/>1. LD / ST<br/>2. store a pushed byte<br/>3. fetch the next byte"]:::work
  ram["Data memory<br/>2048 bytes, one port"]:::store
  back["Answer goes back<br/>to whoever asked"]:::work
  next["each lane: 1 byte<br/>ready (PULL)"]:::store
  answer["Host port<br/>gets its byte"]:::out
  wheel -->|whose turn| pick
  hold --> pick
  mem --> pick
  host --> pick
  ptr <--> pick
  pick -->|cycle 1| ram
  ram -->|"cycle 2, 3"| back
  back --> next
  back --> answer
  classDef work fill:#dbeafe,stroke:#475569,color:#0f172a
  classDef store fill:#fef3c7,stroke:#475569,color:#0f172a
  classDef ctl fill:#dcfce7,stroke:#475569,color:#0f172a
  classDef out fill:#e5e7eb,stroke:#475569,color:#0f172a
```

## One memory for everybody

A memory with one port can do one thing per clock cycle. The slot counter gives the port to lane 0, then
lane 1, ... then the host, and starts again. One round is 9 cycles. Nobody can block anybody, so the
longest wait is always the same: **11 cycles**. This matters more than being fast on average: a program
that meets its deadlines alone also meets them when all other lanes are busy.

Next to the memory each lane has one byte that is ready to be pulled and one byte that waits to be stored.
So `pull` and `push` normally take one cycle.

## The memory map

Every queue has 128 bytes.

| Address | What is there | Direction |
|---|---|---|
| 0x000 | transmit queue of lane 0 | computer to lane |
| 0x080 | transmit queue of lane 1 | computer to lane |
| ... | ... up to lane 7 (0x380) | computer to lane |
| 0x400 | receive queue of lane 0 | lane to computer |
| 0x480 | receive queue of lane 1 | lane to computer |
| ... | ... up to lane 7 (0x780) | lane to computer |

Queues that a program does not use are free memory for `ld` and `st`. The I2C memory program keeps its
contents there, and the USB program its packet buffer.

## Bridges

`ROUTE` of a lane chooses where its `pull` takes bytes from: from the computer (normal) or from the
receive queue of another lane. UART receiver in lane 1, UART transmitter with another speed in lane 2,
`ROUTE[2]` = lane 1: a speed converter, with no computer involved. Only one lane should pull from a queue.

## Reading without losing data

The host port reads one byte ahead, because SPI needs the first bit at once. The byte leaves the queue
only after its last bit was sent. If the computer stops in the middle, nothing is lost.

## Full and empty

Each pointer has one bit more than the address needs. Equal pointers mean empty. Pointers that differ
only in the extra bit mean full. The fill levels are computed when it is the turn of the lane, with
the same subtractor that checks for full and empty. An earlier version had one subtractor per queue; this one needs
25 percent less area.

## How it is tested

`tb/unit/tb_queues.sv` moves random bytes through all queues at the same time, keeps its own copy of
every queue and compares. It also measures the longest wait for the memory.

The details are in the [verification plan](../verification/queues.md).
