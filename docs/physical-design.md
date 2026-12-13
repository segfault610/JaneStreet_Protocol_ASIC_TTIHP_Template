# Layout

This page shows the way from the RTL to the drawing of the chip, and what we learned on the way. The process is IHP 130 nm CMOS5L. The tools are
LibreLane 3.1 and OpenROAD, started by the Tiny Tapeout tools. The finished layout is in the folder `layout/`.

## The area

8 x 4 tiles are 1724 x 711 micrometres. Nine memory blocks take about a quarter of it. They stand at the edges:

| | column 1 | column 2 | column 3 | column 4 | column 5 |
|---|---|---|---|---|---|
| top | chip pins | lane 4 | lane 5 | lane 6 | lane 7 |
| middle | logic | logic | logic | logic | logic |
| bottom | lane 0 | lane 1 | lane 2 | lane 3 | data memory |

Their x positions are not free. The power pins of a memory must lie exactly under the power stripes of the chip, so x is always 3.36 + n x 11.24.

## The problem: wires

CMOS5L has three metal layers for wires between cells, and only one of them (Metal3) runs from left to right. The cells fitted at once, the wires did not.

| Step | Wires that did not fit on Metal3 (estimate) | Conflicts left after routing |
|---|---|---|
| first floorplan, data memory in the middle | 7,801 | about 10,000, stopped |
| data memory moved to the corner | 1,612 | 19 |
| less space kept free by the planner (`GRT_ADJUSTMENT` 0.15) | 0 | **0** |

Two lessons:

* **A large block in the middle is a wall.** Every wire between left and right had to go around it.
* **Do not stop the router too early.** Its first three passes hardly improve anything. The fourth one removed 90 percent of the conflicts.

One idea did not work. Clock gating (one gate instead of a multiplexer at groups of flip-flops) saved 27,500 square micrometres of logic, but needed
38,500 more for clock buffers. It was taken out again.

## The second problem: speed

At first the chip was too slow in the worst case (low voltage and hot): 3.6 ns were missing. The tools did not see it before the end. The reason was a wrong number. The process file says how much
capacitance a wire has, but it ignores the wires next to it. We measured the real values from 23,000 finished wires of this design:

| Layer | Process file (pF per um) | Measured |
|---|---|---|
| Metal2 | 0.00009 | 0.00015 |
| Metal3 | 0.00009 | 0.00021 |
| Metal4 | 0.00009 | 0.00015 |

With the measured values (`LAYERS_RC` in `src/config.json`) the estimate agrees with the final result within 0.1 ns. Then a repair step after the wires are planned
(`RUN_POST_GRT_RESIZER_TIMING`) made the few slow cells stronger.

## Result

| Check | Result |
|---|---|
| Routing conflicts | 0 |
| Antenna violations | 0 |
| Layout equals netlist (LVS) | yes |
| 60 MHz, slow (1.08 V, 125 C) | met, 0.10 ns to spare |
| 60 MHz, typical (1.20 V, 25 C) | met, 6.2 ns to spare |
| 60 MHz, fast (1.32 V, -40 C) | met, 9.8 ns to spare |
| Hold time, all corners | met, at least 0.08 ns to spare |
| Tiny Tapeout precheck | all 10 checks pass |
| System tests on the gates of this layout | 11 of 11 pass |

| Number | Value |
|---|---|
| Cells (without filler) | 31,447 |
| Cell area / memory area | 0.442 / 0.305 square millimetres |
| Wire length | 1.95 metres |
| Estimated power | 15 mW |

131 signals switch more slowly than our own limit of 1.5 ns in the slow corner, and 4 cells drive
a little more load than recommended. The timing above already includes this.

## Why the layout is stored in this repository

GitHub stops every job after 6 hours. The router needs 45 minutes on a PC with 16 threads, but 5 hours and 24 minutes on the two cores of GitHub. In our run
there ([run 49010154859](https://github.com/segfault610/JaneStreet_Protocol_ASIC_TTIHP_Template/actions/runs/49010154859)) the layout was finished without timing
errors after 5 hours and 42 minutes, then the job was stopped while it was drawing the preview picture. We compared the layout of that run with the one from the PC: they
are identical, shape by shape.

For this case the contest allows a layout made on a PC, submitted with Tiny Tapeout's custom GDS action. On every push with code, GitHub now

1. checks that `layout/` was made from exactly this RTL and these settings (`layout/sources.sha256`),
2. runs the Tiny Tapeout precheck on it,
3. runs the system tests on its gates.

After a change of the RTL, step 1 fails until a new layout is made. This takes about 1.5 hours and needs Docker and Python 3.11:

```
git clone https://github.com/TinyTapeout/tt-support-tools tt
pip install -r tt/requirements.txt librelane==3.1.0rc1
tt/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l
tt/tt_tool.py --harden --pdk ihp-sg13cmos5l
N=tt_um_segfault610_polyglot; F=runs/wokwi/final
cp $F/gds/$N.gds $F/lef/$N.lef layout/; cp $F/nl/$N.nl.v layout/$N.v
layout/sources.sh > layout/sources.sha256
```

## A false alarm, checked

The voltage drop report says that power stripes touch the memories at 73 places. The memory's simplified view (LEF) marks a band as blocked there. We compared all
73 places with the real drawing (GDS) of the memory: there is no metal. As a control, the same boxes moved by 12 micrometres do hit metal. So the report is switched off, and LVS checks the
power connections.
