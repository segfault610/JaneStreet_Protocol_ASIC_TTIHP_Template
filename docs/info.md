<!--- This file is the datasheet text for the Tiny Tapeout website. -->

## How it works

Polyglot plays communication protocols in software, with exact timing. It has eight very small processors, called lanes. Each lane runs
its own program of up to 256 instructions, one instruction per clock cycle. An instruction marked `@t` waits for the tick of the lane's
timebase, so a pin changes at an exact clock cycle. If a program is too slow, a flag says so.

A lane has hardware for the things that are too slow in software: CRC of any length up to 32 bits, bit stuffing, NRZI and recovery of the
other side's clock. All of them are settings, so new protocols need no new hardware. Programs exist for UART, SPI (controller and device), I2C
(controller and device), CAN, USB low speed, 10BASE-T Ethernet and WS2812 LEDs.

A computer loads the programs and moves the data over an SPI port. 2048 bytes of memory form a transmit and a receive queue for each lane. Lanes can
also pass data to each other without the computer.

Full documentation: the `docs` folder of the repository. Start with `docs/start-here.md`.

## How to test

1. Set the clock to 60 MHz and reset the chip.
2. Connect an SPI controller: mode 0, at most 15 MHz. ui0 = SCK, ui1 = CS_n, ui2 = MOSI, uo0 = MISO. On the demo board this is the RP2350.
3. Read register 0: send the bytes `00 00 00 00`. The fourth answer is `50`.
4. Send "Hello" with a UART (8N1, 115200 baud) on uo2, using `tools/polyglot.py`:

```python
pg.load(0, program("uart_tx"))
pg.out("uo2", 0, 0)
pg.start(0)
pg.send(0, b"Hello")
```

5. For a complete self test connect uio0 with uio1 and uio2 with uio3, put a 4.7 kOhm resistor to 3.3 V on uio0, uio2 and uio4, and run the rounds
   in `tools/loopback.py`. Lanes then talk to each other with UART, SPI, I2C and CAN at the same time.

## External hardware

None for the self test except two wires and three resistors. For real buses: pull-up resistors for I2C, a transceiver for CAN, 27 ohm series resistors and a 1.5 kOhm
pull-up on D- for USB low speed, and a transformer with resistors for Ethernet.
