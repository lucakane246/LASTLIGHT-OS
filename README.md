# LASTLIGHT OS

LASTLIGHT OS is a bare-metal offline reference computer for a custom Gowin FPGA board. An RV32I soft CPU runs the firmware directly from block RAM initialized by the bitstream. A microSD card holds the reference library, maps, files, and notes. The interface uses a USB keyboard and a 1024 × 600 HDMI display. At power-on, the firmware plays a nine-second grayscale sunrise and opens the home directory.

Start with [the hardware and board test guide](HARDWARE.md), [the keyboard controls](shared/INTERFACE.md), or [the screenshot gallery and captions](screenshots/CAPTIONS.md).

## What you can do

- **Library** browses 1,720 subject folders with 3,284,682 text entries and 123 images on the full card. Search by title prefix or by a word in a title. The reader paginates text and searches within the open document. Whole world maps appear as individual files, one per month. Pan, zoom, or jump to a latitude and longitude. USGS topographic sheets open as complete sheets.
- **Files** shows the FAT32 volume with validated long filenames. The Console can also navigate folders and open TXT files.
- **Notes** saves up to eight editable notes on the full card. Ctrl+S updates the current note. Ctrl+N starts a separate note. Each slot has two on-card generations so an interrupted write can leave the previous save readable.
- **System** reads the FPGA hardware descriptor, active card data, video controller readiness, USB keyboard enumeration, and UART receive overruns. The CPU clock and video mode are configured values reported by the running FPGA image. The board has no monitor identification readout.
- **F2 Console** opens the native command prompt. Enter `help` for commands such as `ls`, `cd`, `cat`, `status`, `mount`, `calc`, and `convert`. Escape returns home. Shift+Escape returns directly home from the app screens.

## Release contents

| Location | Contents |
| --- | --- |
| [cyberdeck.fs](fpga/build/cyberdeck-release/cyberdeck.fs) | Board bitstream for the GW2AR-LV18QN88C8/I7 |
| [Firmware](fpga/firmware/) | C monitor and modules, RISC-V reset assembly, linker script, and board MMIO definitions |
| [RTL](fpga/rtl/) | Verilog for the RV32I core, peripherals, text and image display, USB keyboard, and HDMI |
| [Board source](fpga/board/) | Editable KiCad schematic and four-layer PCB layout |
| [Constraints](fpga/board_video.cst) and [clocks](fpga/board_video.sdc) | FPGA pin assignments and timing requirements |
| [Firmware ELF](fpga/build/monitor.elf) and [ROM bank 0](fpga/program.hex) | Compiled monitor with symbols and FPGA memory initialization. The remaining banks are under `fpga/build/`. |
| [Build script](fpga/tools/build-hardware.sh) and [testbenches](fpga/tb/) | Standalone Bash build and Verilog/SystemVerilog simulation sources with SD fixtures |
| [Verification](verification/RESULTS.md) | Results, timing report, storage checksum, and scope of testing |
| [Screenshots](screenshots/CAPTIONS.md) | 1024 × 600 captures and publication-ready captions |

## Build and verify

Run these commands from the extracted directory. The checksum command verifies the supplied files before any rebuild. The build needs Bash, GNU coreutils, awk, a RISC-V bare-metal GCC toolchain, Yosys, nextpnr-himbaechel with Gowin support, and gowin_pack. Set `CROSS_COMPILE` if your RISC-V toolchain prefix differs from `riscv64-unknown-elf-`.

```sh
sha256sum -c SHA256SUMS
bash fpga/tools/build-hardware.sh
```

The script compiles C and assembly for RV32I, initializes the ROM and RAM banks, synthesizes `board_video_top`, routes it with the specified pin and timing constraints, and writes `fpga/build/rebuilt/cyberdeck.fs`. The supplied bitstream was built from these firmware and RTL sources. The font bitmap, sunrise title bitmap, and USB engine microcode are supplied as build inputs.

## How it works

The CPU runs at 27 MHz with 48 KiB of instruction ROM and 16 KiB of data RAM. It uses memory-mapped I/O for keyboard, UART, SPI microSD, and board status. Text and image bytes cross from the CPU clock domain into the display domain through an asynchronous FIFO. A character grid handles text and a separate 4-bit grayscale framebuffer handles the sunrise and maps. The video pipeline supplies 1024 × 600 active pixels and serializes three TMDS data lanes using Gowin I/O primitives.

The main firmware, `monitor.c`, handles startup, navigation, SD initialization, and FAT32. `archive.inc` reads the indexed archive, pages documents, and samples the grayscale map data. `card_notes.inc` owns the note journal and editor. `shell.inc` handles the console and uses `expressions.inc` for arithmetic. `sunrise.inc` renders the v6 artwork adaptation directly into the display framebuffer at six frames per second.

A port to another RV32I board requires its own pin constraints and clock definitions, compatible memory and peripheral interfaces, and a hardware descriptor or an explicit fallback. The supplied bitstream is board-specific.

## Full offline card

Use `LASTLIGHT-OS-Whole-Maps-SD.img` as a whole-disk image on a card with at least **14,883,628,032 addressable bytes**. The image is a separate download. Check it against [the SD image checksum](verification/LASTLIGHT-OS-Whole-Maps-SD.img.sha256). Whole-disk imaging replaces the card contents.

The image has a FAT32 file volume, an indexed archive and note-journal partition, a FAT32 Originals volume, and a partition for high-resolution imagery and word-search data. Preserve the raw partitions if a desktop offers to format them. Originals includes publisher files and a `MAPS.TAR` with complete world maps and separate USGS scans.

## Verification status

The complete bitstream passed synthesis, post-route timing, and initialized-memory checks for the intended FPGA. Simulation exercised boot, video and UART, USB keyboard input, FAT32, the note and reference interfaces, and map rendering with the full card image. These results support a first SRAM test on a populated board. Electrical bring-up, actual display lock, and physical keyboard and SD compatibility are pending.
