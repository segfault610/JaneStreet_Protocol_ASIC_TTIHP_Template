# Layout

This page shows the way from the RTL to the drawing of the chip, and what we learned on the way. The process is IHP 130 nm CMOS5L. The tools are
LibreLane 3.1 and OpenROAD, started by the Tiny Tapeout action in `.github/workflows/gds.yaml`.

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

One idea did not work. Clock gating (one gate instead of a multiplexer at every flip-flop) saved 27,500 square micrometres of logic, but needed
38,500 more for clock buffers. It was taken out again.

## Status

These results are from the last complete run on a PC. That run still had clock gating in it.

| Check | Result |
|---|---|
| Routing conflicts | 0 |
| Layout equals netlist (LVS) | yes |
| Hold time, all corners | met |
| 60 MHz, typical (1.20 V, 25 C) | met, 4.0 ns to spare |
| 60 MHz, slow (1.08 V, 125 C) | **not met**, 3.6 ns missing |
| Tiny Tapeout precheck | not finished yet |

The slow paths come from weak buffers that drive too many cells. `MAX_TRANSITION_CONSTRAINT` and `PL_RESIZER_SETUP_SLACK_MARGIN` in `src/config.json` are there to fix
that. The next complete run will show if they do.

## A false alarm, checked

The voltage drop report says that power stripes touch the memories at 73 places. The memory's simplified view (LEF) marks a band as blocked there. We compared all
73 places with the real drawing (GDS) of the memory: there is no metal. As a control, the same boxes moved by 12 micrometres do hit metal. So the report is switched off, and LVS checks the
power connections.
