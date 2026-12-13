# The programs

All programs are in `programs/`. The head of each file says what its pins are and what the queues carry.

| Program | Plays | Words | Tested up to |
|---|---|---|---|
| `uart_tx` | UART transmitter | 10 | 1 Mbaud; 3 Mbaud lane to lane |
| `uart_rx` | UART receiver | 16 | 1 Mbaud with the sender clock 2 % off; 3 Mbaud lane to lane |
| `ws2812` | LED strips | 12 | 833 kbit/s |
| `spi_host` | SPI controller, modes 0-3 | 18 | 5 MHz |
| `spi_target` | SPI device, mode 0 | 32 | 3 MHz |
| `i2c_host` | I2C controller, with clock stretching | 46 | 375 kHz |
| `i2c_target` | a 24C02 memory chip | 58 | 375 kHz |
| `can_tx` | CAN sender, with arbitration and acknowledge | 47 | 500 kbit/s |
| `can_rx` | CAN receiver, with CRC check and acknowledge | 50 | 500 kbit/s |
| `usb_device` | USB low-speed device | 200 | 1.5 Mbit/s |
| `eth_tx` | 10BASE-T Ethernet sender | 62 | 10 Mbit/s |
| `eth_rx` | 10BASE-T Ethernet receiver | 34 | 10 Mbit/s, clock 0.5 % off, 4 ns jitter |

"Tested" means in simulation, against a model of the other side. UART, SPI, I2C, CAN and Ethernet also ran on
an [FPGA](fpga.md), lane against lane. None of them has been connected to a real device yet.

## What is inside

**UART receiver.** `wait fall, i0, sync` finds the start bit and places the ticks in the middle of the bits. Then
`in 8 @t`. If the stop bit is not 1, the byte is thrown away.

**CAN.** Everybody on the bus may start at the same time. Each sender reads back the wire while it sends: the one
that sends a 1 and reads a 0 has lost and must stop. That is `jmp collision`. The sender reports 0 = sent,
1 = lost, 2 = nobody acknowledged.

**USB.** A USB device must answer within 7.5 bit times (5 microseconds). The lane checks the address and the CRC of
the request and sends ACK, NAK or data by itself. The computer only prepares the data, and it has plenty of
time for that: until then the lane says "not yet" (NAK). `tools/usb_keyboard.py` is the computer's half. It makes the
chip a USB keyboard.

**Ethernet.** One bit is 6 clock cycles. Between two bits the receiver stores the byte, keeps a copy of the CRC, and
checks whether the line went quiet. The computer gets each frame with its CRC and one status byte: 0 = good.

Real Ethernet and USB cables need a few parts between chip and cable (resistors, and a transformer for
Ethernet). Never connect the chip pins directly to an Ethernet cable.

## Write your own

**The step-by-step guide is [Teach the chip a new protocol](new-protocol.md).** In short:

1. Draw the signal on paper. Mark the moments when something must happen. The distance is your PERIOD.
2. Write one instruction with `@t` per moment. Everything between two ticks must fit into PERIOD cycles.
3. Run it in simulation: copy one of the tests in `tb/system/test_protocols.py`. The shortest one is `uart`.
4. Read the MISSED register (`pg.reg(6)`). If your lane's bit is 1, the program was too slow somewhere.

`programs/ws2812.pga` is a good first example to read and change. It drives WS2812 LED strips: one wire, no clock. A bit is
1.2 microseconds long. A 1 is high for 2/3 of it, a 0 for 1/3. So the tick is one third of a bit:

```
bit:    pin  p0=1 @t     ; first third: always high
        out  1 @t        ; second third: the bit itself
        pin  p0=0 @t     ; last third: always low
        djnz r0, bit
```
