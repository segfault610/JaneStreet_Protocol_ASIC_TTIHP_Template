# Top level (`rtl/tt_um_segfault610_polyglot.sv`)

**Job:** wiring. See the [architecture](../architecture.md) for the picture.

It holds three small things of its own:

* **Reset.** It starts at once and ends together with a clock edge, so all flip-flops start in the same cycle.
* **Lane reset.** A lane whose RUN bit is 0 stays in reset. Its program memory then belongs to the host port.
* **Event flags.** Four bits that every lane and the computer can set (`sig`) and wait for (`wait event`).
  The waiting lane clears the flag. If a set and a clear meet, the set wins: no event is lost.

## Pins

| Pins | Use |
|---|---|
| ui0-2, uo0-1 | [host port](host.md) |
| ui3-7 | 5 protocol inputs |
| uo2-7 | 6 protocol outputs |
| uio0-7 | 8 protocol pins, both directions |

## How it is tested

Every system test uses the whole chip, see the [verification plan](../verification/system.md).
