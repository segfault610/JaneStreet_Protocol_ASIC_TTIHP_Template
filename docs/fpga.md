# FPGA prototype

The chip RTL runs unchanged on a Chameleon96 board (Intel Cyclone V with two ARM cores) at 60 MHz.

![Setup](img/fpga.svg)

The harness `fpga/rtl/polyglot_harness.sv` adds three things around the chip: registers that Linux can reach, an SPI
sender for the host port, and wires with pull-ups between the pins. Pins uio0-uio1 and uio2-uio3 are tied together,
so a controller and a target share a bus.

## Result

Every byte is random and is compared after its round trip.

| Test | Lanes busy | Result |
|---|---|---|
| UART + SPI + I2C + CAN, both ends, at the same time | 8 | 797 rounds, 143,396 bytes, no error |
| Ethernet, 10 Mbit/s | 2 | 3,353 frames, 261,534 bytes, no error |
| Bridge: UART 1 Mbaud in, 3 Mbaud out, no computer | 4 | 1,829 rounds, 219,480 bytes, no error |

The chip uses 5,844 logic blocks (ALMs), 14 percent of the FPGA, and the slowest path has 3.6 ns to spare at 60 MHz.

## Do it yourself

```
make -C fpga/sim                                        # first simulate the harness (1 minute)
TEMPLATE=<base project> BUILD=<folder> fpga/build.sh    # Quartus Lite 20.1, about 10 minutes
fpga/load.sh <folder>                                   # load it, no reboot
python3 fpga/run_board.py 20                            # 20 seconds per test
```

The base project holds the memory and pin settings of the board. It comes from Intel's tools and is not in this repository.

The image is loaded with a device-tree overlay: Linux programs the FPGA while it runs. The start-up image of the board is not touched.
After a reboot the board is as before.

`tools/loopback.py` contains the tests. They only need the host port, so they will also run on the real chip with two wires.
