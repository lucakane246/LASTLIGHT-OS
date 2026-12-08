# LASTLIGHT OS hardware

This release targets the custom `cyberdeckPrimaryBrain` board in the [KiCad schematic](fpga/board/cyberdeckPrimaryBrain.kicad_sch) and [PCB layout](fpga/board/cyberdeckPrimaryBrain.kicad_pcb). The PCB outline is **81 × 66.5 mm**, with four copper layers. The schematic and layout are the references for component values and wiring. The design has been checked against the firmware pin assignments. No assembled-board electrical measurements are included.

| Reference | Role |
| --- | --- |
| U1, Y1 | Gowin GW2AR-LV18QN88C8/I7 in QN88, with an external 27 MHz oscillator on FPGA pin 80 |
| J1, U2, U3 | 5 V input on USB-C. U2 AP2112K-3.3 supplies 3.3 V. U3 TPS62822 supplies the 1.0 V core rail. J1 carries power and USB-C configuration connections. |
| J2 | USB-A host for a directly attached USB boot keyboard. The D− and D+ lines use FPGA pins 71 and 72, 22 Ω series resistors, and host pull-downs. |
| J3 | Separate programming and UART header. The board uses an external JTAG adapter. |
| J4 | microSD socket in SPI mode. CS, MOSI, CLK, MISO use pins 48, 49, 51, 52. R25 is the 47 kΩ MISO pull-up to 3.3 V in the supplied board revision. |
| J5 | HDMI Type A. FPGA lane pairs are 33/34 for D2, 35/36 for D1, 37/38 for D0, and 39/40 for clock. The PCB has DDC and HPD circuitry. The firmware sends a fixed video mode and leaves DDC disabled. |
| U4 | W25Q32JVSS external SPI configuration flash. The firmware ROM is part of the FPGA image programmed through JTAG. |
| SW1 | FPGA RECONFIG. Pressing it can replace a temporary SRAM configuration with the flash contents. |
| FPGA pin 10 | Heartbeat LED output driven from the board clock. |

The display target uses 1024 × 600 active pixels out of 1344 × 636 total timing. A 51.3 MHz pixel clock gives approximately 60 Hz refresh. A 256.5 MHz clock drives the DDR TMDS serializers. The LCD must accept this exact timing. No panel-specific electrical or timing test has been completed.

The board layout describes the computer PCB. Enclosure, screen mounting, external power supply, battery, and charging hardware are separate assembly choices. Runtime and power figures require measurements of the assembled unit.

## J3 pinout

| Pin | Signal | Connection |
| --- | --- | --- |
| 1 | +3.3 V | Target-voltage reference if the programmer requires it |
| 2 | GND | Common ground |
| 3 | JTAG TCK | Programmer TCK |
| 4 | JTAG TDI | Programmer TDI |
| 5 | JTAG TDO | Programmer TDO |
| 6 | JTAG TMS | Programmer TMS |
| 7 | UART TX | Adapter RX at 3.3 V logic |
| 8 | UART RX | Adapter TX at 3.3 V logic |

Confirm orientation against the square pin-1 pad in the layout. Power the board through J1, using J3 pin 1 for voltage reference only.

## First power-on

1. With a populated PCB and a current-limited 5 V supply at J1, verify the 3.3 V and 1.0 V rails before attaching the programmer.
2. Connect a Gowin-compatible JTAG adapter to J3. Select the exact FPGA part and program [the supplied bitstream](fpga/build/cyberdeck-release/cyberdeck.fs) into SRAM first. This gives a temporary test configuration.
3. Connect the display and wait for the sunrise and home directory. The serial recovery interface on J3 runs at **115200 baud, 8N1**, using 3.3 V logic. The boot bitmap is sent to video. The directory banner is mirrored to serial after startup.
4. Attach a direct USB keyboard and insert the prepared microSD card. Open System to check the card and keyboard, then use Library and Notes to test reads and a save. Test a power cycle and reload the note before considering a persistent flash install.
