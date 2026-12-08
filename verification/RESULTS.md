# Verification

## Bitstream

The target is GW2AR-LV18QN88C8/I7. Yosys synthesis and the nextpnr-himbaechel route completed. The initialized instruction ROM, data RAM, and USB microcode entries were checked against the input files and against the routed memories. The image uses 42 of 46 FPGA block RAMs.

| Clock domain | Required | Post-route maximum |
| --- | ---: | ---: |
| CPU and console FIFO write | 27.00 MHz | 37.94 MHz |
| USB keyboard | 60.00 MHz | 82.63 MHz |
| Video and console FIFO read | 51.30 MHz | 56.85 MHz |

The 256.5 MHz TMDS clock uses hardened clock and serializer resources. Its PLL topology, clock divider, and serializer clock inputs were checked structurally. The [timing report](../fpga/build/cyberdeck-release/timing.json), [routing log](../fpga/build/cyberdeck-release/place-route.log), [memory checks](../fpga/build/cyberdeck-release/memory-check.log), and [pin audit](board-pin-audit.txt) give the underlying evidence.

## Behavior

- The native CPU clock counter produced 54 boot bitmap frames at 6 fps, then the home directory. The framebuffer simulation checked grayscale output, frame updates, and return to text.
- CPU-to-video and UART simulations checked the directory, Console, status, serial byte ordering, malformed serial input recovery, and UART queue overrun reporting.
- USB pin-level simulation exercised enumeration and keyboard reports. The SD simulation exercised FAT32 reads, and the native preview used the full card image for the library and maps.
- The final firmware preview captured the sunrise, library search, document reader, FAT32 file list, note save, Console, and live System status. Screenshots are in the [gallery](../screenshots/CAPTIONS.md).

Raw test outputs are in [test output](test-output/). The separate full SD image was checked for its text, graphics, title, and word index structure. See [SD image validation](sd-image-validation.txt).

## Reproduce selected simulations

Run from the extracted package with the included firmware memory images and fixtures. The compact framebuffer test uses Icarus Verilog and the firmware and SD tests use Verilator.

```sh
cd fpga
mkdir -p build/checks
iverilog -g2012 -s image_framebuffer_tb -o build/checks/framebuffer \
    tb/image_framebuffer_tb.sv rtl/console_writer.v rtl/image_framebuffer.v
vvp build/checks/framebuffer

verilator --binary --timing -Wno-fatal -j 4 --Mdir build/checks/flow \
    --top-module release_flow_tb tb/release_flow_tb.sv rtl/*.v
build/checks/flow/Vrelease_flow_tb

verilator --binary --timing -Wno-fatal -j 4 --Mdir build/checks/storage \
    --top-module monitor_sd_tb tb/monitor_sd_tb.sv tb/sdhc_card_model.sv rtl/*.v
build/checks/storage/Vmonitor_sd_tb +scenario=good
```

The standalone build script regenerated a bitstream byte for byte identical to the supplied release. See [rebuild verification](rebuild.txt).

The package was built with RISC-V GCC 14.2.0, Yosys 0.71+128, and nextpnr-himbaechel 0.11.1-127-gc54af70b. Digital simulation and timing closure cannot establish that the populated PCB will power up, that the physical HDMI link will lock, or that a particular keyboard and microSD card work on the assembled unit.
