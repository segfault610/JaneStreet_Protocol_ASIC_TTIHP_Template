# Instruction set

This is the complete reference. To learn it with an example, read [Teach the chip a new protocol](new-protocol.md).

One instruction is 16 bits and takes one clock cycle (plus the time it waits). Programs are text files,
`tools/pgasm.py` turns them into numbers. A program has room for 256 words.

```
python3 tools/pgasm.py programs/uart_tx.pga               # show the listing
python3 tools/pgasm.py programs/uart_tx.pga -D PERIOD=60  # change a constant
```

```
.equ NAME 123          ; a constant
label:  ldi  r0, 5     ; everything after ; is a comment
        djnz r0, label
```

## Extras that many instructions accept

| Extra | Meaning |
|---|---|
| `@t` | wait for the next tick, then act |
| `side 0`, `side 1`, `side toggle` | in the same cycle set the clock pin CK to 0, to 1, or toggle it |

Both work with: `nop halt ret sync irq sig clr tog pin dir out in wait`, the operations between registers (`mov add sub and or xor shr swp`), `mov` to a
special register, `pull` and `push`. Instructions with a number (`ldi`, `addi`, ...), `jmp`, `call` and `cfg` accept neither. `djnz` accepts `side` but not `@t`.

## Pins

| Instruction | What it does |
|---|---|
| `pin p0=1 p2=0` | set output levels, all in the same cycle |
| `dir p0=1` | 1 = drive the pin, 0 = let it go |
| `tog p0+ck` | toggle pins |
| `wait low, i1` | wait until I1 is 0. Also `high`, `rise`, `fall`, `edge` |
| `wait event, 2` | wait for event flag 2, then clear it |
| `..., sync` | restart the timebase at this moment: the next tick comes PHASE cycles later |
| `..., timeout` | give up after r3 + 1 ticks; then `jmp timeout` is true. r3 counts down |

## Bits

| Instruction | What it does |
|---|---|
| `out 8` | send 8 bits from TSR over P0 (1 to 15 bits) |
| `out 1, crc` | send from the CRC register. Also `zero`, `one` |
| `out 0` | send the stuffed bit that is still due, if there is one |
| `in 8, i2` | receive 8 bits from I2 into RSR |
| `in 0` | take the stuffed bit that is still due, if there is one |
| `..., raw` | skip CRC and bit stuffing |
| `..., inv` | invert the bit on the line |
| `..., quad` | 4 bits at a time over P0-P3 |
| `clr crc0` | CRC = 0. `crc1`: CRC = all ones. `path`: forget the run of bits, take I0 as the idle level. `flags`: MISSED, timeout and stuffing error off. Combine with `+` |

With `@t`, each bit waits for its own tick.

## Registers

| Instruction | What it does | Flags |
|---|---|---|
| `ldi r0, 7` | r0 = 7 (0 to 255, upper half 0) | - |
| `ldih r0, 2` | upper half of r0 = 2 | - |
| `addi`, `subi`, `cmpi` `r0, 5` | add, subtract, only compare | z c |
| `andi`, `ori`, `xori` `r0, 5` | logic; `andi` also clears the upper half | z |
| `mov`, `add`, `sub`, `and`, `or`, `xor` `r0, r1` | r0 = r0 (op) r1 | z c |
| `shr r0, r1` | r0 = r1 shifted right by 1, the lost bit goes to c | z c |
| `swp r0, r1` | r0 = r1 with both halves swapped | z |
| `mov tsr, r0` | also `crcl crch period phase outs dirs` | - |

The second operand can also be `tsr rsr crcl crch pins` (I3..I0), `time` (clock cycles until the next tick) or
`status` = {missed, stuffing error, timeout, c, quiet ticks[3:0]}.

## Jumps

| Instruction | Jumps if |
|---|---|
| `jmp there` | always |
| `jmp z,` `nz,` `c,` `nc,` | the flags say so |
| `jmp i0,` `!i0,` `i1,` `!i1,` | the input is 1 / 0 |
| `jmp timeout,` | the last `wait` gave up |
| `jmp txempty,` / `rxfull,` | nothing to pull / no room to push |
| `jmp idle,` | I0 did not change for N ticks, see `cfg edge` |
| `jmp stufferr,` | a stuffed bit was wrong |
| `jmp collision,` | I0 is not what P0 sends: somebody else drives the wire |
| `jmp missed,` | a deadline was missed |
| `djnz r0, there` | r0 - 1 is not 0 |
| `call there`, `ret` | subroutine, one level deep |

## Data

| Instruction | What it does |
|---|---|
| `pull tsr` | next byte from the transmit queue; waits if it is empty. Or `r0`-`r3` |
| `pull r0, high` | into the upper half, the lower half stays |
| `pull tsr, busy` | an empty queue counts as a missed deadline |
| `push rsr` | a byte into the receive queue; or `r0`-`r3`, `push r0, high` |
| `ld r0, [r1]` | byte from the data memory. Also into `tsr`. `, inc`: r1 + 1 afterwards |
| `st r0, [r1]` | byte to the data memory. Also from `rsr`. `, inc` works too |
| `irq` | set the interrupt flag of this lane |
| `sig 5` | set event flags 0 and 2 (the number is a mask) |
| `sync` / `sync period` | next tick after PHASE / PERIOD cycles |
| `halt` | stop until the computer restarts the lane |

`ld` and `st` take 3 to 11 cycles, because the memory is shared.

## Settings

| Instruction | Meaning |
|---|---|
| `cfg period, 520` | clock cycles between two ticks (2 words) |
| `cfg frac, 213` | plus 213/256 of a cycle |
| `cfg phase, 260` | clock cycles from a sync to the tick (2 words) |
| `cfg bits, MSB + NRZI + 6` | any of `MSB NRZI STUFF_SAME DIFF` plus the stuffing length (0 = off) |
| `cfg edge, SYNC_BOTH + (2<<2)` | which edges of I0 restart the timebase (`SYNC_RISE SYNC_FALL SYNC_BOTH`), and after how many quiet ticks `idle` is true |
| `cfg poly, 0xEDB88320` | CRC polynomial, mirrored (4 words) |

## Encoding

`[15:12]` is the operation. Most instructions continue with `[11]` = `@t`, `[10:9]` = side (0 none, 1 toggle,
2 low, 3 high) and `[8:0]` = argument.

| Op | Instruction | Argument |
|---|---|---|
| 0 | nop halt ret sync irq sig clr tog | `[8:5]` which one, in this order; `[4:0]` mask |
| 1 | pin, dir | `[8]` dir, `[7:4]` which pins, `[3:0]` values |
| 2 | out | `[8:5]` count, `[4]` raw, `[3]` inv, `[2]` quad, `[1:0]` tsr crc zero one |
| 3 | in | `[8:5]` count, `[4]` raw, `[3]` inv, `[2]` quad, `[1:0]` input |
| 4 | wait | `[8:6]` low high rise fall edge event, `[5:4]` input, `[3]` sync, `[2]` timeout |
| 5 | jmp | `[11:8]` condition, in the order of `COND` in `pgasm.py`; `[7:0]` address |
| 6 | djnz | `[11:10]` side, `[9:8]` register, `[7:0]` address |
| 7 | call | `[7:0]` address |
| 8 | ldi ldih addi subi | `[11:10]` which one, `[9:8]` register, `[7:0]` number |
| 9 | andi ori xori cmpi | same |
| 10 | mov add sub and or xor shr swp | `[8:6]` which one, `[5:4]` target, `[3:0]` source |
| 11 | mov to special register | `[7:4]` tsr crcl crch period phase outs dirs, `[1:0]` register |
| 12 | pull, push | `[8]` push, `[7]` busy, `[6]` high, `[2:0]` register, 4 = tsr/rsr |
| 13 | cfg | `[11:8]` setting byte, `[7:0]` value |
| 14 | ld, st | `[8]` st, `[7]` inc, `[5:4]` address register, `[2:0]` register, 4 = tsr/rsr |
| 15 | not used | stops the lane and sets ILLEGAL |
